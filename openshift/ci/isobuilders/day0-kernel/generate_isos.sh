#!/usr/bin/env bash

set -euo pipefail

SCRIPTDIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

print_usage() {
    echo "Usage: ${0} <WORKDIR> <PULL_SECRET_FILE>"
}

print_step() {
  echo "#############################################"
  echo "${1}"
  echo "#############################################"
}

print_step "Checking parameters"
WORKDIR="${1:-}"
PULL_SECRET_FILE="${2:-}"
if [[ -z "${WORKDIR}" ]]; then
    echo "ERROR: <WORKDIR> not provided"
    print_usage
    exit 1
fi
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

# Propagate the build overrides to the child scripts only when they are set;
# otherwise generate_appliance.sh applies its built-in defaults.
if [[ -n "${SSH_PUB_KEY:-}" ]]; then
    export SSH_PUB_KEY
fi
if [[ -n "${IMAGE_OPENPEROUTER_OPERATOR:-}" ]]; then
    export IMAGE_OPENPEROUTER_OPERATOR
fi
if [[ -n "${OCP_RELEASE_VERSION:-}" ]]; then
    export OCP_RELEASE_VERSION
fi
if [[ -n "${OPENSHIFT_RELEASE_IMAGE:-}" ]]; then
    export OPENSHIFT_RELEASE_IMAGE
fi

print_step "Running script generate_appliance.sh"
"${SCRIPTDIR}/appliance/generate_appliance.sh" "${WORKDIR}" "${PULL_SECRET_FILE}"
print_step "Running script generate_config_image.sh"
"${SCRIPTDIR}/configimage/generate_config_image.sh" "${WORKDIR}" "${PULL_SECRET_FILE}"
