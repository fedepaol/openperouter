#!/usr/bin/env bash
# generate_appliance.sh - Build an OpenShift appliance ISO and embed
# OpenPERouter quadlets, configs, registry mirrors, DNS overrides,
# and the ignition hack agent into it.
#
# Usage: generate_appliance.sh <WORKDIR> <PULL_SECRET_FILE>
#
#   WORKDIR           Working directory where all artifacts are
#                     generated (required, created if it does not exist)
#   PULL_SECRET_FILE  Path to the pull secret JSON file (required)
#
# The script generates appliance-config.yaml from the .base template,
# injects the pull secret, then builds and patches the appliance ISO.
#
# The ISO is written to <WORKDIR>/appliance/appliance.iso
#
# Requires: coreos-installer, jq, yq, butane, podman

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
WORKDIR="$(realpath "${WORKDIR}")"
if [[ -e "${WORKDIR}" ]] && ! [[ -d "${WORKDIR}" ]]; then
    echo "ERROR: WORKDIR ${WORKDIR} must be non-existing or a directory"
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

print_step "Setting optional parameters from environment"
APPLIANCE_IMAGE="${APPLIANCE_IMAGE:-quay.io/edge-infrastructure/openshift-appliance:latest}"
OCP_RELEASE_VERSION="${OCP_RELEASE_VERSION:-5.0}"
OPENSHIFT_RELEASE_IMAGE="${OPENSHIFT_RELEASE_IMAGE:-quay.io/openshift-release-dev/ocp-release:5.0.3-x86_64}"
IMAGE_OPENPEROUTER_OPERATOR="${IMAGE_OPENPEROUTER_OPERATOR:-quay.io/redhat-user-workloads/telco-5g-tenant/openperouter-operator-5-0:latest}"

print_step "Making sure applicance directory exists"
APPLIANCE_DIR="${WORKDIR}/appliance/"
mkdir -p "${APPLIANCE_DIR}"

print_step "Generate appliance-config.yaml from base template"
BASE_CONFIG="${SCRIPTDIR}/resources/appliance-config.yaml.base"
CONFIG="${APPLIANCE_DIR}/appliance-config.yaml"
if [[ ! -f "${BASE_CONFIG}" ]]; then
    echo "ERROR: Base config not found: ${BASE_CONFIG}"
    exit 1
fi
PULL_SECRET="$(jq -c . "${PULL_SECRET_FILE}")"
CONFIG_TMP=$(mktemp -p "${APPLIANCE_DIR}")
cp "${BASE_CONFIG}" "${CONFIG}"

print_step "Set pull secret"
yq -y ".pullSecret = $(echo "${PULL_SECRET}" | jq -R .)" "${CONFIG}" > "${CONFIG_TMP}"
mv "${CONFIG_TMP}" "${CONFIG}"

print_step "Replace OCP release image"
yq -y ".ocpRelease = {version: \"${OCP_RELEASE_VERSION}\", url: \"${OPENSHIFT_RELEASE_IMAGE}\"}" "${CONFIG}" > "${CONFIG_TMP}"
mv "${CONFIG_TMP}" "${CONFIG}"

print_step "Set additionalImages"
# shellcheck disable=SC2140
yq -y ".additionalImages = ["\
"{name: \"${IMAGE_OPENPEROUTER_OPERATOR}\"},"\
"{name: \"quay.io/mavazque/ign-converter:latest\"},"\
"{name: \"registry.redhat.io/rhel9/support-tools:latest\"}]" "${CONFIG}" > "${CONFIG_TMP}"
mv "${CONFIG_TMP}" "${CONFIG}"

print_step "Clean any previous build so the appliance tool doesn't skip"
APPLIANCE_ISO="${APPLIANCE_DIR}/appliance.iso"
sudo podman run -it --rm --privileged --net=host \
    -v "${APPLIANCE_DIR}:/assets:Z" \
    "${APPLIANCE_IMAGE}" clean

print_step "Build the appliance live ISO"
sudo podman run -it --rm --pull newer --privileged --net=host \
    -v "${APPLIANCE_DIR}:/assets:Z" \
    "${APPLIANCE_IMAGE}" build live-iso --log-level=trace
if [[ ! -f "${APPLIANCE_ISO}" ]]; then
    echo "ERROR: Appliance ISO not found after build: ${APPLIANCE_ISO}"
    exit 1
fi
echo "==> Appliance ISO built: ${APPLIANCE_ISO}"

print_step "Copying extra files to workdir"
EXTRAS_DIR="${WORKDIR}/extras"
# Remove any copy from a previous run so that re-runs do not nest
# extras/extras/ or keep stale, already patched files around.
rm -rf "${EXTRAS_DIR}"
cp -a "${SCRIPTDIR}/../extras" "${EXTRAS_DIR}"

print_step "Patch the ISO with OpenPERouter content and hack agent"
# The appliance tool writes cache/*/cluster-resources into APPLIANCE_DIR,
# so it serves as both the config dir and the ocp_dir for patching.
export IMAGE_OPENPEROUTER_OPERATOR
"${SCRIPTDIR}/patch_appliance.sh" "${APPLIANCE_ISO}" "${APPLIANCE_DIR}" "${EXTRAS_DIR}"
