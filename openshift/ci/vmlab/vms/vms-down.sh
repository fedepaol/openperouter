#!/usr/bin/env bash
# Usage: ./vms/vms-down.sh
#
# Invoked by lab-down.sh. Tears down the libvirt domains and networks
# created by vms-up.sh.

set -eu -o pipefail

LIBVIRT_WORKDIR="${LIBVIRT_WORKDIR:-/var/lib/libvirt/images/openpe-lab}"

VIRSH=(virsh -c qemu:///system)
NAMES=(master-0 master-1 master-2 worker-0 worker-1)

for i in "${!NAMES[@]}"; do
    NAME="${NAMES[${i}]}"
    DOMAIN="openpe-${NAME}"
    if "${VIRSH[@]}" dominfo "${DOMAIN}" >/dev/null 2>&1; then
        "${VIRSH[@]}" destroy "${DOMAIN}" || true
        "${VIRSH[@]}" undefine "${DOMAIN}" || true
    fi
    PF_DOMAIN="pf-${NAME}"
    if "${VIRSH[@]}" net-info "${PF_DOMAIN}" >/dev/null 2>&1; then
        "${VIRSH[@]}" net-destroy "${PF_DOMAIN}" || true
        "${VIRSH[@]}" net-undefine "${PF_DOMAIN}" || true
    fi
done
for NETWORK in openpe-underlay openpe-management; do
    "${VIRSH[@]}" net-destroy "${NETWORK}" || true
    "${VIRSH[@]}" net-undefine "${NETWORK}" || true
done
rm -rf "${LIBVIRT_WORKDIR}"
