#!/usr/bin/env bash
# Usage: ./frr/frr-up.sh
#
# Invoked by lab-up.sh. All configuration is done via optional environment
# variables (defaults below).

set -euo pipefail

SCRIPTDIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
RESOURCESDIR="${SCRIPTDIR}/resources/"
CONTAINER_RUNTIME="podman" # Note: Only supported and tested runtime.

# Optional environment variables
VM_BRIDGE="${VM_BRIDGE:-opelabu-br}"
HOST_BRIDGE="${HOST_BRIDGE:-opelabh-br}"
PODNAME="${POD_NAME:-external}"
VM_MAPPING="${VM_MAPPING:-to-vm}"
HOST_MAPPING="${HOST_MAPPING:-to-host}"
HOST_BRIDGE_IP="${HOST_BRIDGE_IP:-192.168.123.1/24}"
CONTAINER_NETWORK_IP="${CONTAINER_NETWORK_IP:-192.168.123.2/24}"
FRR_IMAGE="${FRR_IMAGE:-quay.io/frrouting/frr:10.7.1}"
DNSMASQ_IMAGE="${DNSMASQ_IMAGE:-localhost/dnsmasq:1.00}"
CHRONY_IMAGE="${CHRONY_IMAGE:-docker.io/dockurr/chrony:4}"
LOOPBACK_IPV4="${LOOPBACK_IPV4:-10.100.0.1/32}"
LOOPBACK_IPV6="${LOOPBACK_IPV6:-fc00:0:20::1/128}"
ISIS_NET="${ISIS_NET:-49.0001.0000.0000.0020.00}"
SRV6_SOURCE="${SRV6_SOURCE:-fd00:20::1}"
SRV6_PREFIX="${SRV6_PREFIX:-fd00:20::/48}"
API_VIP="${API_VIP:-192.168.110.10}"
INGRESS_VIP="${INGRESS_VIP:-192.168.110.11}"
CLUSTER_NAME="${CLUSTER_NAME:-sno-lab}"
BASE_DOMAIN="${BASE_DOMAIN:-example.com}"
VRF_NAME="${VRF_NAME-red}"
VRF_TABLE="${VRF_TABLE:-1100}"
ASN="${ASN:-65500}"
HOST_ASN="${HOST_ASN:-65501}"
ENCAPS_BEHAVIOR="${ENCAPS_BEHAVIOR:-H_Encaps_Red}"
BGP_PEERS_OPENSHIFT="${BGP_PEERS_OPENSHIFT:-fd00::2,fd00::3,fd00::4,fd00::5,fd00::6}"
VRF_LOOPBACK_NAME="${VRF_LOOPBACK_NAME:-lored}"
VRF_LOOPBACK_IPV4="${VRF_LOOPBACK_IPV4:-10.10.20.1/32}"
VRF_LOOPBACK_IPV6="${VRF_LOOPBACK_IPV6:-fc00:10:20::1/128}"
# DNS_IPV4 expects a comma separated list of DNS servers, IPv4 only. If empty, get_dns_ipv4 will
# automatically determine DNS servers using nmcli.
DNS_IPV4="${DNS_IPV4:-}"

# Functions

# get_dns_ipv4 lists all IPv4 DNS servers from NetworkManager's devices and returns them as
# a comma separated list.
get_dns_ipv4() {
  if [ -n "${DNS_IPV4}" ]; then
    echo "${DNS_IPV4}"
    return
  fi
  { nmcli -t -g IP4.DNS dev show | tr '|' '\n' ; \
    awk '$1 == "nameserver" {print $2}' /etc/resolv.conf ; } |
    sed 's/ /\n/g' | \
    grep -v '^$' | grep -v '^127' | grep -v ':' | sort -u |
    tr '\n' ',' | sed 's/,$//' || true
}

DNS_IPV4="$(get_dns_ipv4)"
if [ -z "${DNS_IPV4}" ]; then
  echo "Could not determine list of DNS servers. Aborting."
  exit 1
fi
echo "Using the following IPv4 DNS servers: ${DNS_IPV4}"

# Settings for the init container
INIT_CONTAINER_NAME="${PODNAME}-init"
INIT_CONTAINER_LOOPBACK_IPV4="${LOOPBACK_IPV4}"
INIT_CONTAINER_LOOPBACK_IPV6="${LOOPBACK_IPV6}"
INIT_CONTAINER_VM_IFACE="${VM_MAPPING}"
INIT_CONTAINER_HOST_IFACE="${HOST_MAPPING}"
INIT_CONTAINER_HOST_IFACE_IP="${CONTAINER_NETWORK_IP}"
INIT_CONTAINER_VRF_NAME="${VRF_NAME}"
INIT_CONTAINER_VRF_TABLE="${VRF_TABLE}"
INIT_CONTAINER_VRF_LOOPBACK_NAME="${VRF_LOOPBACK_NAME}"
INIT_CONTAINER_VRF_LOOPBACK_IPV4="${VRF_LOOPBACK_IPV4}"
INIT_CONTAINER_VRF_LOOPBACK_IPV6="${VRF_LOOPBACK_IPV6}"

# Settings for the FRR container (external pod)
FRR_CONTAINER_NAME="${PODNAME}-frr"
FRR_CONTAINER_UPDATE_SOURCE="${LOOPBACK_IPV6%/*}"
FRR_CONTAINER_VM_IFACE="${VM_MAPPING}"
FRR_CONTAINER_ISIS_NET="${ISIS_NET}"
FRR_CONTAINER_SRV6_SOURCE="${SRV6_SOURCE}"
FRR_CONTAINER_SRV6_PREFIX="${SRV6_PREFIX}"
FRR_CONTAINER_VRF_NAME="${VRF_NAME}"
FRR_CONTAINER_ASN="${ASN}"
FRR_CONTAINER_HOST_ASN="${HOST_ASN}"
FRR_CONTAINER_ROUTE_DISTINGUISHER="${LOOPBACK_IPV4%/*}:2"
FRR_CONTAINER_ROUTE_TARGET="${ASN}:2"
FRR_CONTAINER_ENCAPS_BEHAVIOR="${ENCAPS_BEHAVIOR}"
FRR_CONTAINER_BGP_PEERS_OPENSHIFT="${BGP_PEERS_OPENSHIFT}"
FRR_CONTAINER_HOST_BGP_PEER="${HOST_BRIDGE_IP%/*}"
FRR_CONTAINER_ROUTER_ID="${LOOPBACK_IPV4%/*}"
FRR_CONTAINER_ADVERTISE_NETWORKS_IPV4="${CONTAINER_NETWORK_IP},${LOOPBACK_IPV4},${VRF_LOOPBACK_IPV4}"
FRR_CONTAINER_ADVERTISE_NETWORKS_IPV6="${LOOPBACK_IPV6},${VRF_LOOPBACK_IPV6}"

# Settings for the dnsmasq container (external pod)
DNSMASQ_CONTAINER_NAME="${PODNAME}-dnsmasq"
DNSMASQ_CONTAINER_LISTEN_ADDRESS_IPV4="${VRF_LOOPBACK_IPV4%/*}"
DNSMASQ_CONTAINER_API_VIP="${API_VIP}"
DNSMASQ_CONTAINER_INGRESS_VIP="${INGRESS_VIP}"
DNSMASQ_CONTAINER_CLUSTER_DOMAIN="${CLUSTER_NAME}.${BASE_DOMAIN}"
DNSMASQ_CONTAINER_DNS_IPV4="${DNS_IPV4}"
DNSMASQ_CONTAINER_VRF_NAME="${VRF_NAME}"

# Settings for the chrony container (external pod)
CHRONY_CONTAINER_NAME="${PODNAME}-chrony"

# Settings for the host namespaces FRR container
HOST_CONTAINER_NAME="host-frr"
HOST_CONTAINER_BRIDGE="${HOST_BRIDGE}"
HOST_CONTAINER_BRIDGE_IP="${HOST_BRIDGE_IP}"
HOST_CONTAINER_ASN="${HOST_ASN}"
HOST_CONTAINER_EXTERNAL_ASN="${ASN}"
HOST_CONTAINER_EXTERNAL_BGP_PEER="${CONTAINER_NETWORK_IP%/*}"
HOST_CONTAINER_ROUTER_ID="${HOST_BRIDGE_IP%/*}"

# Determining bash flags for subscripts.
BASH_FLAGS=()
[[ $- =~ x ]] && BASH_FLAGS=(-x)

# Build required local container images.
"${BASH}" "${BASH_FLAGS[@]}" "${SCRIPTDIR}/dockerfiles/build-container-images.sh"

# Podman networking setup
# - Connect host to external pod
"${CONTAINER_RUNTIME}" network create \
  --disable-dns \
  --driver bridge \
  --ipam-driver none \
  --interface-name "${HOST_BRIDGE}" \
   "${HOST_BRIDGE}"

# - Connect VMs to external pod
"${CONTAINER_RUNTIME}" network create \
  --disable-dns \
  --driver bridge \
  --ipam-driver none \
  --interface-name "${VM_BRIDGE}" \
   "${VM_BRIDGE}"

# Create external pod - routes via SRv6 to the OpenShift VMs, and via eBGP to the host network
"${CONTAINER_RUNTIME}" pod create \
  --name "${PODNAME}" \
  --network podman:interface_name=eth0 \
  --network "${HOST_BRIDGE}:interface_name=${HOST_MAPPING}" \
  --network "${VM_BRIDGE}:interface_name=${VM_MAPPING}"

"${CONTAINER_RUNTIME}" create \
  --pod "${PODNAME}" \
  --privileged \
  --init-ctr always \
  --name "${INIT_CONTAINER_NAME}" \
  -v "${RESOURCESDIR}/command-init.sh:/command.sh" \
  --env "LOOPBACK_IPV4=${INIT_CONTAINER_LOOPBACK_IPV4}" \
  --env "LOOPBACK_IPV6=${INIT_CONTAINER_LOOPBACK_IPV6}" \
  --env "VM_IFACE=${INIT_CONTAINER_VM_IFACE}" \
  --env "HOST_IFACE=${INIT_CONTAINER_HOST_IFACE}" \
  --env "HOST_IFACE_IP=${INIT_CONTAINER_HOST_IFACE_IP}" \
  --env "VRF_NAME=${INIT_CONTAINER_VRF_NAME}" \
  --env "VRF_TABLE=${INIT_CONTAINER_VRF_TABLE}" \
  --env "VRF_LOOPBACK_NAME=${INIT_CONTAINER_VRF_LOOPBACK_NAME}" \
  --env "VRF_LOOPBACK_IPV4=${INIT_CONTAINER_VRF_LOOPBACK_IPV4}" \
  --env "VRF_LOOPBACK_IPV6=${INIT_CONTAINER_VRF_LOOPBACK_IPV6}" \
  "${FRR_IMAGE}" \
  /command.sh

"${CONTAINER_RUNTIME}" create \
  --pod "${PODNAME}" \
  --privileged \
  --name "${FRR_CONTAINER_NAME}" \
  -v "${RESOURCESDIR}/command-frr.sh:/command.sh" \
  --env "UPDATE_SOURCE=${FRR_CONTAINER_UPDATE_SOURCE}" \
  --env "VM_IFACE=${FRR_CONTAINER_VM_IFACE}" \
  --env "ISIS_NET=${FRR_CONTAINER_ISIS_NET}" \
  --env "SRV6_SOURCE=${FRR_CONTAINER_SRV6_SOURCE}" \
  --env "SRV6_PREFIX=${FRR_CONTAINER_SRV6_PREFIX}" \
  --env "VRF_NAME=${FRR_CONTAINER_VRF_NAME}" \
  --env "ASN=${FRR_CONTAINER_ASN}" \
  --env "HOST_ASN=${FRR_CONTAINER_HOST_ASN}" \
  --env "ROUTE_DISTINGUISHER=${FRR_CONTAINER_ROUTE_DISTINGUISHER}" \
  --env "ROUTE_TARGET=${FRR_CONTAINER_ROUTE_TARGET}" \
  --env "ENCAPS_BEHAVIOR=${FRR_CONTAINER_ENCAPS_BEHAVIOR}" \
  --env "BGP_PEERS_OPENSHIFT=${FRR_CONTAINER_BGP_PEERS_OPENSHIFT}" \
  --env "HOST_BGP_PEER=${FRR_CONTAINER_HOST_BGP_PEER}" \
  --env "ROUTER_ID=${FRR_CONTAINER_ROUTER_ID}" \
  --env "ADVERTISE_NETWORKS_IPV4=${FRR_CONTAINER_ADVERTISE_NETWORKS_IPV4}" \
  --env "ADVERTISE_NETWORKS_IPV6=${FRR_CONTAINER_ADVERTISE_NETWORKS_IPV6}" \
  --entrypoint '["/sbin/tini", "--"]' \
  "${FRR_IMAGE}" \
  /command.sh

"${CONTAINER_RUNTIME}" create \
  --pod "${PODNAME}" \
  --privileged \
  --name "${DNSMASQ_CONTAINER_NAME}" \
  -v "${RESOURCESDIR}/command-dnsmasq.sh:/command.sh" \
  --env "LISTEN_ADDRESS_IPV4=${DNSMASQ_CONTAINER_LISTEN_ADDRESS_IPV4}" \
  --env "API_VIP=${DNSMASQ_CONTAINER_API_VIP}" \
  --env "INGRESS_VIP=${DNSMASQ_CONTAINER_INGRESS_VIP}" \
  --env "CLUSTER_DOMAIN=${DNSMASQ_CONTAINER_CLUSTER_DOMAIN}" \
  --env "DNS_IPV4=${DNSMASQ_CONTAINER_DNS_IPV4}" \
  --env "VRF_NAME=${DNSMASQ_CONTAINER_VRF_NAME}" \
  --entrypoint '["/sbin/tini", "--"]' \
  "${DNSMASQ_IMAGE}" \
  /command.sh

"${CONTAINER_RUNTIME}" create \
  --pod "${PODNAME}" \
  --privileged \
  --name "${CHRONY_CONTAINER_NAME}" \
  "${CHRONY_IMAGE}"

"${CONTAINER_RUNTIME}" pod start "${PODNAME}"

# Create host networked FRR container - exchanges routes via eBGP with the external FRR container
"${CONTAINER_RUNTIME}" create \
  --privileged \
  --network host \
  --name "${HOST_CONTAINER_NAME}" \
  -v "${RESOURCESDIR}/command-host-frr.sh:/command.sh" \
  --env "CONTAINER_BRIDGE=${HOST_CONTAINER_BRIDGE}" \
  --env "CONTAINER_BRIDGE_IP=${HOST_CONTAINER_BRIDGE_IP}" \
  --env "ASN=${HOST_CONTAINER_ASN}" \
  --env "EXTERNAL_ASN=${HOST_CONTAINER_EXTERNAL_ASN}" \
  --env "EXTERNAL_BGP_PEER=${HOST_CONTAINER_EXTERNAL_BGP_PEER}" \
  --env "ROUTER_ID=${HOST_CONTAINER_ROUTER_ID}" \
  --entrypoint '["/sbin/tini", "--"]' \
  "${FRR_IMAGE}" \
  /command.sh

"${CONTAINER_RUNTIME}" start "${HOST_CONTAINER_NAME}"
