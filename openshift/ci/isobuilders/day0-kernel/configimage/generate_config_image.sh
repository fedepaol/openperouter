#!/usr/bin/env bash
# generate_config_image.sh - Build the agent config-image ISO (rawconfig mode).
#
# Compiles MachineConfig manifests from rawconfig butane sources, then runs
# `openshift-install agent create config-image` to produce the config-image
# ISO that the appliance mounts at first boot.
#
# Usage: generate_config_image.sh <WORKDIR> <PULL_SECRET_FILE>
#
#   WORKDIR           Working directory holding the appliance build
#                     output; openshift-install is taken from
#                     <WORKDIR>/appliance/cache (required, must exist)
#   PULL_SECRET_FILE  Path to the pull secret JSON file (required)
#
# The ISO is written to <WORKDIR>/configimage/agentconfig.noarch.iso
#
# Requires: butane, jq, yq

set -euo pipefail

SCRIPTDIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

print_usage() {
    echo "Usage: ${0} <WORKDIR> <PULL_SECRET_FILE>"
}

print_step() {
  echo "============================================="
  echo "${1}"
  echo "============================================="
}

print_step "Checking parameters"
WORKDIR="${1:-}"
PULL_SECRET_FILE="${2:-}"
if [[ -z "${WORKDIR}" ]]; then
    echo "ERROR: <WORKDIR> not provided"
    print_usage
    exit 1
fi
if ! [[ -d "${WORKDIR}" ]]; then
    echo "ERROR: WORKDIR ${WORKDIR} must exist and be a directory"
    print_usage
    exit 1
fi
if [[ -z "${PULL_SECRET_FILE}" || ! -f "${PULL_SECRET_FILE}" ]]; then
    echo "ERROR: Pull secret file not found: ${PULL_SECRET_FILE:-<not provided>}"
    print_usage
    exit 1
fi

print_step "Checking dependencies"
if ! echo '{}' | yq -y '.' > /dev/null 2>&1; then
    echo "ERROR: python yq required (pip install yq)" >&2
    exit 1
fi

print_step "Use openshift-install from the appliance cache"
APPLIANCE_CACHE="${WORKDIR}/appliance/cache"
OPENSHIFT_INSTALL=$(find "${APPLIANCE_CACHE}" -name 'openshift-install' -type f 2>/dev/null | head -1)
if [[ -z "${OPENSHIFT_INSTALL}" || ! -x "${OPENSHIFT_INSTALL}" ]]; then
    echo "ERROR: openshift-install not found in ${APPLIANCE_CACHE}. Build the appliance first."
    exit 1
fi
echo "Using: ${OPENSHIFT_INSTALL}"

print_step "Prepare config-image work directory"
CONFIG_IMAGE_DIR="$(realpath "${WORKDIR}/configimage/")"
mkdir -p "${CONFIG_IMAGE_DIR}"

print_step "Generate install-config.yaml from base template with injected pull secret"
PULL_SECRET="$(jq -c . "${PULL_SECRET_FILE}")"
RESOURCES_DIR="${SCRIPTDIR}/resources"
yq -y ".pullSecret = $(echo "${PULL_SECRET}" | jq -R .)" \
    "${RESOURCES_DIR}/install-config.yaml.base" > "${CONFIG_IMAGE_DIR}/install-config.yaml"

cp "${RESOURCES_DIR}/agent-config.yaml" "${CONFIG_IMAGE_DIR}/"

print_step "Remove namespace fields that cause strict diff failures in the appliance's load-config-iso.sh"
sed -i '/^  namespace:/d' "${CONFIG_IMAGE_DIR}/agent-config.yaml"
sed -i '/^  namespace:/d' "${CONFIG_IMAGE_DIR}/install-config.yaml"

print_step "Generate MachineConfig manifests from rawconfig butane sources"
EXTRAS_DIR="${WORKDIR}/extras"
EXTRA_MANIFESTS_DIR="${CONFIG_IMAGE_DIR}/openshift"
"${SCRIPTDIR}/generate_machineconfigs.sh" "${EXTRAS_DIR}" "${EXTRA_MANIFESTS_DIR}"

print_step "Create the config-image ISO"
"${OPENSHIFT_INSTALL}" --log-level=debug --dir="${CONFIG_IMAGE_DIR}" agent create config-image

print_step "Copy auth files alongside the ISO for wait-for access"
if [[ -d "${CONFIG_IMAGE_DIR}/auth" ]]; then
    echo "  Auth files available at ${CONFIG_IMAGE_DIR}/auth/"
fi

echo "==> Done: ${CONFIG_IMAGE_DIR}/agentconfig.noarch.iso"
