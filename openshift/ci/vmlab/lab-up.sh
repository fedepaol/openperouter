#!/usr/bin/env bash
# Usage: ./vmlab/lab-up.sh /path/to/appliance.iso /path/to/agentconfig.noarch.iso

set -euo pipefail

SCRIPTDIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck disable=SC1091
source "${SCRIPTDIR}"/common.sh

print_step "Verifying input parameters"
if (( EUID != 0 )) || (( ${#} != 2 )); then
  print_usage
  exit 1
fi
APPLIANCE_IMAGE="$(realpath "${1}")"
CONFIG_IMAGE="$(realpath "${2}")"
if ! [[ -f "${APPLIANCE_IMAGE}" && -f "${CONFIG_IMAGE}" ]]; then
  print_usage
  exit 1
fi

print_step "Defining constants"
LIBVIRT_WORKDIR="/var/lib/libvirt/images/openpe-lab"
VM_BRIDGE="opelabu-br"
HOST_BRIDGE="opelabh-br"

print_step "Defining configurable variables"
MIN_DISK="100"
MASTER_MEMORY="${MASTER_MEMORY:-16384}"
MASTER_DISK="${MASTER_DISK:-${MIN_DISK}}"
MASTER_VCPU="${MASTER_VCPU:-8}"
WORKER_MEMORY="${WORKER_MEMORY:-8192}"
WORKER_DISK="${WORKER_DISK:-${MIN_DISK}}"
WORKER_VCPU="${WORKER_VCPU:-4}"

for VALUE in \
  "${MASTER_MEMORY}" \
  "${MASTER_DISK}" \
  "${MASTER_VCPU}" \
  "${WORKER_MEMORY}" \
  "${WORKER_DISK}" \
  "${WORKER_VCPU}"; do
    [[ "${VALUE}" =~ ^[1-9][0-9]*$ ]] || print_fatal 'VM sizing must be positive integers'
done
(( MASTER_DISK >= MIN_DISK )) || print_fatal "MASTER_DISK must be at least ${MIN_DISK}"
(( WORKER_DISK >= MIN_DISK )) || print_fatal "WORKER_DISK must be at least ${MIN_DISK}"

print_step "Verifying dependencies (binaries)"
for COMMAND in podman sudo virsh qemu-img ip sysctl envsubst jq iptables iptables-save; do
    command -v "${COMMAND}" >/dev/null || print_fatal "Missing command: ${COMMAND}"
done
[[ -e /dev/kvm ]] || print_fatal 'KVM is required'

print_step "Verifying dependencies (podman and libvirt)"
VIRSH=(virsh -c qemu:///system)
"${VIRSH[@]}" list --all >/dev/null || print_fatal 'Cannot connect to system libvirt'
podman info >/dev/null || print_fatal 'Cannot connect to Podman'

print_step "Checking that libvirt resources were properly cleaned up from previous run"
for NETWORK in openpe-underlay openpe-management; do
    if "${VIRSH[@]}" net-info "${NETWORK}" >/dev/null 2>&1; then
        print_fatal "libvirt network already exists: ${NETWORK}"
    fi
done
NAMES=(master-0 master-1 master-2 worker-0 worker-1)
for NAME in "${NAMES[@]}"; do
    if "${VIRSH[@]}" dominfo "openpe-${NAME}" >/dev/null 2>&1; then
        print_fatal "libvirt domain already exists: openpe-${NAME}"
    fi
done

print_step "Checking that podman resources were properly cleaned up from previous run"
for name in "${VM_BRIDGE}" "${HOST_BRIDGE}"; do
    if podman network inspect "${name}" >/dev/null 2>&1; then
        print_fatal "podman network already exists: ${name}"
    fi
done
if podman pod inspect external >/dev/null 2>&1; then
    print_fatal "podman pod already exists: external"
fi
if podman inspect host-frr >/dev/null 2>&1; then
    print_fatal "podman container already exists: host-frr"
fi

print_step "Making sure that working directory is gone"
[[ ! -e "${LIBVIRT_WORKDIR}" ]] || print_fatal 'Lab files already exist; run lab-down.sh first'

print_step "Creating working directory"
mkdir -p "${LIBVIRT_WORKDIR}"

print_step "Copying images to working directory"
cp "${APPLIANCE_IMAGE}" "${LIBVIRT_WORKDIR}"
cp "${CONFIG_IMAGE}" "${LIBVIRT_WORKDIR}"

print_step "Setting up infrastructure with the following interfaces"
print_interfaces

print_step "Determining bash flags"
BASH_FLAGS=()
[[ $- =~ x ]] && BASH_FLAGS=(-x)

print_step "Creating external FRR"
"${BASH}" "${BASH_FLAGS[@]}" "${SCRIPTDIR}/frr/frr-up.sh"

print_step "Configuring VMs"
MASTER_MEMORY="${MASTER_MEMORY}" MASTER_DISK="${MASTER_DISK}" MASTER_VCPU="${MASTER_VCPU}" \
  WORKER_MEMORY="${WORKER_MEMORY}" WORKER_DISK="${WORKER_DISK}" WORKER_VCPU="${WORKER_VCPU}" \
    "${BASH}" "${BASH_FLAGS[@]}" "${SCRIPTDIR}/vms/vms-up.sh"

print_step "Configuring DNS"
# TBD: In theory, the following should work instead of a static entry in /etc/hosts.
# However, NetworkManager is very finicky:
# cat <<EOF > /etc/NetworkManager/conf.d/lab-dns-servers.conf
# [global-dns-domain-*]
# servers=10.100.0.1
# EOF
# systemctl restart NetworkManager
DNS_LINE="192.168.110.10 api.sno-lab.example.com"
if ! grep -q "${DNS_LINE}" /etc/hosts; then
  echo "${DNS_LINE}" >> /etc/hosts
fi

print_step "Enabling traffic from the virtual cluster to reach the outside world"
sysctl -w net.ipv4.ip_forward=1
iptables_rules_up

print_success 'OpenPERouter lab installed.'
