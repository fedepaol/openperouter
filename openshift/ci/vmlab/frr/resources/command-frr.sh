#!/usr/bin/env bash

set -euo pipefail
set -x

LOOPBACK="lo"
FRR_CONF_DIR="/etc/frr/"

echo "Building the neighbor list"
NEIGHBOR_LIST=""
OLD_IFS="${IFS}"
IFS=","
for BGP_PEER in ${BGP_PEERS_OPENSHIFT}; do
  NEIGHBOR_LIST="${NEIGHBOR_LIST} neighbor ${BGP_PEER} peer-group PE-NODES
"
done
IFS="${OLD_IFS}"

echo "Building the IPv4 unicast network statements"
NETWORKS_LIST_IPV4=""
OLD_IFS="${IFS}"
IFS=","
for NETWORK in ${ADVERTISE_NETWORKS_IPV4}; do
  NETWORKS_LIST_IPV4="${NETWORKS_LIST_IPV4} network ${NETWORK}
"
done
IFS="${OLD_IFS}"

echo "Building the IPv6 unicast network statements"
NETWORKS_LIST_IPV6=""
OLD_IFS="${IFS}"
IFS=","
for NETWORK in ${ADVERTISE_NETWORKS_IPV6}; do
  NETWORKS_LIST_IPV6="${NETWORKS_LIST_IPV6} network ${NETWORK}
"
done
IFS="${OLD_IFS}"

echo "Creating FRR configuration..."
mkdir -p "${FRR_CONF_DIR}"
cat > "${FRR_CONF_DIR}/frr.conf" <<EOF
log file /etc/frr/frr.log debug
!
debug zebra events
debug zebra nht
debug zebra kernel
debug zebra rib
debug zebra nexthop
debug zebra vxlan
debug bgp neighbor-events
debug bgp updates
debug bgp keepalives
debug bgp nht
debug bgp zebra
debug bfd network
debug bfd peer
debug bfd zebra
!
interface ${VM_IFACE}
 ipv6 router isis PE
exit
!
interface ${LOOPBACK}
 ipv6 router isis PE
 isis passive
exit
!
router isis PE
 is-type level-1
 net ${ISIS_NET}
 lsp-gen-interval 2
 log-adjacency-changes
 log-pdu-drops
 segment-routing srv6
  locator MAIN
 exit
exit
!
router bgp ${ASN}
 bgp router-id ${ROUTER_ID}
 no bgp ebgp-requires-policy
 no bgp default ipv4-unicast
 no bgp network import-check
 bgp log-neighbor-changes
 !
 neighbor PE-NODES peer-group
 neighbor PE-NODES capability extended-nexthop
 neighbor PE-NODES remote-as ${ASN}
 neighbor PE-NODES update-source ${UPDATE_SOURCE}
${NEIGHBOR_LIST}
 !
 segment-routing srv6
  locator MAIN
  encap-behavior ${ENCAPS_BEHAVIOR}
 exit
 !
 address-family ipv4 vpn
  neighbor PE-NODES activate
 exit-address-family
 !
 address-family ipv6 vpn
  neighbor PE-NODES activate
 exit-address-family
exit
!
router bgp ${ASN} vrf ${VRF_NAME}
 bgp router-id ${ROUTER_ID}
 no bgp ebgp-requires-policy
 no bgp default ipv4-unicast
 no bgp network import-check
 sid vpn per-vrf export auto
 neighbor HOST peer-group
 neighbor HOST remote-as ${HOST_ASN}
 neighbor HOST capability extended-nexthop
 neighbor ${HOST_BGP_PEER} peer-group HOST
 !
 address-family ipv4 unicast
${NETWORKS_LIST_IPV4}
  rd vpn export ${ROUTE_DISTINGUISHER}
  rt vpn both ${ROUTE_TARGET}
  export vpn
  import vpn
  neighbor HOST activate
 exit-address-family
 !
 address-family ipv6 unicast
${NETWORKS_LIST_IPV6}
  rd vpn export ${ROUTE_DISTINGUISHER}
  rt vpn both ${ROUTE_TARGET}
  export vpn
  import vpn
  neighbor HOST activate
 exit-address-family
exit
!
segment-routing
 srv6
  encapsulation
   source-address ${SRV6_SOURCE}
  exit
  locators
   locator MAIN
    prefix ${SRV6_PREFIX} block-len 32 node-len 16 func-bits 16
    behavior usid
   exit
  exit
 exit
exit
!
end
EOF

cat > "${FRR_CONF_DIR}/daemons" <<EOF
zebra=yes
bgpd=yes
isisd=yes
staticd=yes
bfdd=yes
ospfd=no
ospf6d=no
ripd=no
ripngd=no
pimd=no
ldpd=no
nhrpd=no
eigrpd=no
babeld=no
sharpd=no
pbrd=no
fabricd=no
vrrpd=no
pathd=no
EOF

cat > "${FRR_CONF_DIR}/vtysh.conf" <<EOF
service integrated-vtysh-config
EOF

echo "FRR config written to ${FRR_CONF_DIR}/"

echo "Running FRR"
/usr/lib/frr/docker-start
