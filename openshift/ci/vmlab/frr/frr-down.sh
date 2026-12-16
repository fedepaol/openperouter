#!/usr/bin/env bash
# Usage: ./frr/frr-down.sh
#
# Invoked by lab-down.sh. Optional environment variables must match the
# ones used at lab-up time (defaults below).

set -euo pipefail

CONTAINER_RUNTIME="podman" # Note: Only supported and tested runtime.

VM_BRIDGE="${VM_BRIDGE:-opelabu-br}"
HOST_BRIDGE="${HOST_BRIDGE:-opelabh-br}"
PODNAME="${POD_NAME:-external}"
FRR_HOST_CONTAINER_NAME="host-frr"

"${CONTAINER_RUNTIME}" pod stop "${PODNAME}" || true
"${CONTAINER_RUNTIME}" pod rm "${PODNAME}" || true

for IFACE in "${HOST_BRIDGE}" "${VM_BRIDGE}"; do
  "${CONTAINER_RUNTIME}" network rm "${IFACE}" || true
done

"${CONTAINER_RUNTIME}" stop "${FRR_HOST_CONTAINER_NAME}" || true
"${CONTAINER_RUNTIME}" rm "${FRR_HOST_CONTAINER_NAME}" || true
