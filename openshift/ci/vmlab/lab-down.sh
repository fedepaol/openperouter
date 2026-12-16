#!/usr/bin/env bash
# Usage: ./vmlab/lab-down.sh

set -euo pipefail

if (( EUID != 0 )); then
    echo "Usage: sudo ${0}" >&2
    exit 1
fi

SCRIPTDIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck disable=SC1091
source "${SCRIPTDIR}"/common.sh

print_step "Determining bash flags"
BASH_FLAGS=()
[[ $- =~ x ]] && BASH_FLAGS=(-x)

print_step "Tearing down libvirt components"
"${BASH}" "${BASH_FLAGS[@]}" "${SCRIPTDIR}/vms/vms-down.sh"

print_step "Tearing down podman components"
"${BASH}" "${BASH_FLAGS[@]}" "${SCRIPTDIR}/frr/frr-down.sh"

print_step "Removing DNS"
DNS_LINE="192.168.110.10 api.sno-lab.example.com"
sed -i "/${DNS_LINE}/d" /etc/hosts

print_step "Disabling iptables rules from the virtual cluster to reach the outside world"
iptables_rules_down

print_success 'OpenPERouter lab removed.'
