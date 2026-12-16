#!/usr/bin/env bash
# Usage: ./vms/vms-up.sh
#
# Invoked by lab-up.sh. Requires the MASTER_MEMORY, MASTER_DISK, MASTER_VCPU,
# WORKER_MEMORY, WORKER_DISK and WORKER_VCPU environment variables to be set.

set -eu -o pipefail

SCRIPTDIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# Required environment variables
# shellcheck disable=SC2269
MASTER_MEMORY="${MASTER_MEMORY}"
# shellcheck disable=SC2269
MASTER_DISK="${MASTER_DISK}"
# shellcheck disable=SC2269
MASTER_VCPU="${MASTER_VCPU}"
# shellcheck disable=SC2269
WORKER_MEMORY="${WORKER_MEMORY}"
# shellcheck disable=SC2269
WORKER_DISK="${WORKER_DISK}"
# shellcheck disable=SC2269
WORKER_VCPU="${WORKER_VCPU}"

echo "  Masters:"
echo "    mem: ${MASTER_MEMORY}"
echo "    disk: ${MASTER_DISK}G"
echo "    vcpu: ${MASTER_VCPU}"
echo ""
echo "  Workers:"
echo "    mem: ${WORKER_MEMORY}"
echo "    disk: ${WORKER_DISK}G"
echo "    vcpu: ${WORKER_VCPU}"
echo ""

# Optional configurable variables
LIBVIRT_WORKDIR="${LIBVIRT_WORKDIR:-/var/lib/libvirt/images/openpe-lab}"
VM_BRIDGE="${VM_BRIDGE:-opelabu-br}"
HOST_BRIDGE="${HOST_BRIDGE:-opelabh-br}"

# Constants
UNDERLAY_MACS=(
    00:fb:7c:be:b9:43
    00:fb:7c:be:b9:46
    00:fb:7c:be:b9:49
    00:fb:7c:be:b9:4c
    00:fb:7c:be:b9:4f
)
IDLE_MACS=(
    00:fb:7c:be:b9:44
    00:fb:7c:be:b9:47
    00:fb:7c:be:b9:4a
    00:fb:7c:be:b9:4d
    00:fb:7c:be:b9:50
)
MANAGEMENT_MACS=(
    00:fb:7c:be:b9:45
    00:fb:7c:be:b9:48
    00:fb:7c:be:b9:4b
    00:fb:7c:be:b9:4e
    00:fb:7c:be:b9:51
)
NAMES=(master-0 master-1 master-2 worker-0 worker-1)

VIRSH=(virsh -c qemu:///system)

# Define libvirt networks
export VM_BRIDGE
envsubst < "${SCRIPTDIR}/xml/underlay-net.xml" > "${LIBVIRT_WORKDIR}/underlay.xml"
envsubst < "${SCRIPTDIR}/xml/management-net.xml" > "${LIBVIRT_WORKDIR}/management.xml"
for NETWORK in underlay management; do
    "${VIRSH[@]}" net-define "${LIBVIRT_WORKDIR}/${NETWORK}.xml"
    "${VIRSH[@]}" net-start "openpe-${NETWORK}"
done

# Create VMs
# PCI buses 1/2/3 give the guests enp1s0/enp2s0/enp3s0.
# enp2s0 MACs match agent-config.yaml.
export LIBVIRT_WORKDIR
for i in "${!NAMES[@]}"; do
    NAME="${NAMES[${i}]}"
    export VM_NAME="openpe-${NAME}"
    export NODE_NAME="${NAME}"
    export IDLE_MAC="${IDLE_MACS[${i}]}"
    export UNDERLAY_MAC="${UNDERLAY_MACS[${i}]}"
    export MANAGEMENT_MAC="${MANAGEMENT_MACS[${i}]}"
    export VM_MEMORY_MIB="${MASTER_MEMORY}"
    export VM_VCPUS="${MASTER_VCPU}"
    export VM_DISK="${MASTER_DISK}"
    if [[ "${NAME}" =~ "worker-" ]]; then
      export VM_MEMORY_MIB="${WORKER_MEMORY}"
      export VM_VCPUS="${WORKER_VCPU}"
      export VM_DISK="${WORKER_DISK}"
    fi
    export VM_DISK_IMAGE="${LIBVIRT_WORKDIR}/${NAME}.qcow2"

    qemu-img create -f qcow2 "${VM_DISK_IMAGE}" "${VM_DISK}G"
    
    envsubst < "${SCRIPTDIR}/xml/pf-emulation-net.xml" > "${LIBVIRT_WORKDIR}/${NAME}-pf.xml"
    "${VIRSH[@]}" net-define "${LIBVIRT_WORKDIR}/${NAME}-pf.xml"
    "${VIRSH[@]}" net-start "pf-${NAME}"

    envsubst < "${SCRIPTDIR}/xml/domain.xml" > "${LIBVIRT_WORKDIR}/${NAME}.xml"
    "${VIRSH[@]}" define "${LIBVIRT_WORKDIR}/${NAME}.xml"
    "${VIRSH[@]}" start "openpe-${NAME}"

    ip link set "pf-${NAME}" type bridge vlan_filtering 1
done
