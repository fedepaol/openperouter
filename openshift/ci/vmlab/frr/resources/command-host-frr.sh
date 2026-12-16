#!/usr/bin/env bash

set -euo pipefail
set -x

LOOPBACK="lo"
FRR_CONF_DIR="/etc/frr/"

echo "Assigning IP address ${CONTAINER_BRIDGE_IP} to interface ${CONTAINER_BRIDGE}"
ip address add dev "${CONTAINER_BRIDGE}" "${CONTAINER_BRIDGE_IP}"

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
router bgp ${ASN}
 bgp router-id ${ROUTER_ID}
 no bgp ebgp-requires-policy
 no bgp default ipv4-unicast
 no bgp network import-check
 bgp log-neighbor-changes
 !
 neighbor EXTERNAL peer-group
 neighbor EXTERNAL capability extended-nexthop
 neighbor EXTERNAL remote-as ${EXTERNAL_ASN}
 neighbor ${EXTERNAL_BGP_PEER} peer-group EXTERNAL
 !
 address-family ipv4 unicast
  network 0.0.0.0/0
  neighbor EXTERNAL activate
 exit-address-family
 !
 address-family ipv6 unicast
  neighbor EXTERNAL activate
 exit-address-family

exit
!
end
EOF

cat > "${FRR_CONF_DIR}/daemons" <<EOF
zebra=yes
bgpd=yes
isisd=no
staticd=yes
bfdd=no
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
