#!/usr/bin/env bash
# generate_machineconfigs.sh - Compile MachineConfig manifests from
# butane sources (openperouter-master/worker, dns, registry).
#
# Usage: generate_machineconfigs.sh <extras_dir> <output_dir>
#
#   EXTRAS_DIR  Directory containing the extras files, used as the butane
#               files-dir (required, must exist)
#   OUTPUT_DIR  Directory where the MachineConfig YAML files are written
#
# Requires: butane

set -euo pipefail

SCRIPTDIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# Check dependencies
if ! command -v butane &>/dev/null; then
    echo "ERROR: butane is required but not found. Install with: sudo dnf install butane"
    exit 1
fi

# Check input parameters
EXTRAS_DIR="${1}"
if [[ ! -d "${EXTRAS_DIR}" ]]; then
    echo "ERROR: Extra asset directory not found: ${EXTRAS_DIR}"
    exit 1
fi
OUTPUT_DIR="${2}"

echo "==> Generating MachineConfig manifests into ${OUTPUT_DIR}..."
mkdir -p "${OUTPUT_DIR}"
# Remove manifests left by a previous run.
rm -f "${OUTPUT_DIR}"/*.yaml

# Compile every butane file.
RESOURCES_DIR="${SCRIPTDIR}/resources"
for BU in "${RESOURCES_DIR}"/*.bu; do
    NAME="$(basename "${BU}" .bu)"
    echo "  ${NAME}.bu"
    butane --strict --files-dir="${EXTRAS_DIR}" "${BU}" -o "${OUTPUT_DIR}/${NAME}.yaml"
done

echo "  set-cluster-mtu.yaml"
cp "${EXTRAS_DIR}/config/set-cluster-mtu.yaml" "${OUTPUT_DIR}/set-cluster-mtu.yaml"

if [[ -v SSH_PUB_KEY ]]; then
  for ROLE in master worker; do
    echo "  ${ROLE}-ssh.yaml"
    cat <<EOF > "${OUTPUT_DIR}/${ROLE}-ssh.yaml"
apiVersion: machineconfiguration.openshift.io/v1
kind: MachineConfig
metadata:
  labels:
    machineconfiguration.openshift.io/role: ${ROLE}
  name: 99-${ROLE}-ssh
spec:
  config:
    ignition:
      version: 3.1.0
    passwd:
      users:
      - name: core
        sshAuthorizedKeys:
        - ${SSH_PUB_KEY}
EOF
  done
fi

echo "==> MachineConfig manifests generated."
