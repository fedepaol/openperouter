#!/usr/bin/env bash
# patch_appliance.sh - Patch an existing appliance ISO by embedding
# OpenPERouter rawconfig quadlets, configs, registry mirrors, DNS overrides,
# and the ignition hack agent into it.
#
# This compiles openperouter-master.bu (the single source of truth for file
# lists and systemd units) and merges the resulting ignition with
# appliance-specific extras (registry mirrors, DNS, SSH key).
#
# Usage: patch_appliance.sh <APPLIANCE_ISO> <OCP_DIR> <EXTRAS_DIR>
#
#   APPLIANCE_ISO         Path to the appliance ISO to patch
#   OCP_DIR               OCP working directory containing cache/*/cluster-resources
#   EXTRAS_DIR            Directory containing the extras files
#
# Requires: coreos-installer, jq, yq, butane

set -euo pipefail

SCRIPTDIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# ============================================================
# Capture and verify inputs
# ============================================================
APPLIANCE_ISO="${1}"
OCP_DIR="${2}"
EXTRAS_DIR="${3}"

if [[ ! -f "${APPLIANCE_ISO}" ]]; then
    echo "ERROR: Appliance ISO not found: ${APPLIANCE_ISO}"
    exit 1
fi

if [[ ! -d "${OCP_DIR}" ]]; then
    echo "ERROR: OCP asset directory not found: ${OCP_DIR}"
    exit 1
fi

if [[ ! -d "${EXTRAS_DIR}" ]]; then
    echo "ERROR: Extra asset directory not found: ${EXTRAS_DIR}"
    exit 1
fi

# ============================================================
# Create temporary working directory
# ============================================================
TMP_DIR=$(mktemp -d)
trap 'rm -rf "${TMP_DIR}"' EXIT

# ============================================================
# Replace openperouter-operator image in quadlet files
# This is a temporary hack until https://github.com/openperouter/openperouter/pull/961 and its
# downstream version land.
# ============================================================
if [[ -z "${IMAGE_OPENPEROUTER_OPERATOR:-}" ]]; then
  echo "IMAGE_OPENPEROUTER_OPERATOR must be set and non-empty."
  exit 1
fi
echo "Patching appliance images with IMAGE_OPENPEROUTER_OPERATOR: ${IMAGE_OPENPEROUTER_OPERATOR}"
for FILE in "${EXTRAS_DIR}"/quadlets/*.container; do
  sed -i 's|^Image=.*|Image='"${IMAGE_OPENPEROUTER_OPERATOR}"'|' "${FILE}"
done

# ============================================================
# Compile openperouter-master.bu → ignition
# ============================================================
RAWCONFIG_BU="${SCRIPTDIR}/../configimage/resources/openperouter-master.bu"
if [[ ! -f "${RAWCONFIG_BU}" ]]; then
    echo "ERROR: openperouter-master.bu not found: ${RAWCONFIG_BU}"
    exit 1
fi

echo "==> Compiling openperouter-master.bu..."

# butane --raw on an openshift-variant .bu outputs ignition JSON directly
# (without --raw it would produce a MachineConfig YAML wrapper)
butane --raw --strict --files-dir="${EXTRAS_DIR}" "${RAWCONFIG_BU}" \
    > "${TMP_DIR}/openperouter.ign"

# ============================================================
# Build extras ignition (registry mirrors, SSH key)
# ============================================================
echo "==> Building appliance extras..."

STAGING="${TMP_DIR}/staging"
mkdir -p "${STAGING}"

BU="${TMP_DIR}/extras.bu"
BU_FILES=""
BU_UNITS=""

# --- Generate registries.conf drop-in ---
REGISTRIES_CONF="${STAGING}/appliance-mirrors.conf"
CLUSTER_RESOURCES="${OCP_DIR}/cache/"*"/cluster-resources"
{
    for YAML_FILE in ${CLUSTER_RESOURCES}/idms-oc-mirror.yaml ${CLUSTER_RESOURCES}/itms-oc-mirror.yaml; do
        if [[ ! -f "${YAML_FILE}" ]]; then
            continue
        fi
        if [[ "${YAML_FILE}" == *idms* ]]; then
            DIGEST_ONLY="true"
        else
            DIGEST_ONLY="false"
        fi
        yq -r '.spec.imageDigestMirrors // .spec.imageTagMirrors // [] | .[] | .source as $src | .mirrors[] | [$src, .] | @tsv' "${YAML_FILE}" | \
        while IFS=$'\t' read -r SOURCE MIRROR; do
            cat <<TOML

[[registry]]
  prefix = ""
  location = "${SOURCE}"
  mirror-by-digest-only = ${DIGEST_ONLY}

  [[registry.mirror]]
    location = "${MIRROR}"
    insecure = true
TOML
        done
    done
} > "${REGISTRIES_CONF}"

# The appliance embeds additionalImages into its local registry but the
# auto-generated IDMS/ITMS only cover OCP release images.  Add a mirror
# rule so that registry.redhat.io pulls (e.g. toolbox, support-tools)
# are served from the appliance registry.
cat >> "${REGISTRIES_CONF}" <<TOML

[[registry]]
  prefix = ""
  location = "registry.redhat.io"
  mirror-by-digest-only = false

  [[registry.mirror]]
    location = "registry.appliance.openshift.com:22625"
    insecure = true
TOML

if [[ -s "${REGISTRIES_CONF}" ]]; then
    BU_FILES+="    - path: /etc/containers/registries.conf.d/appliance-mirrors.conf
      mode: 0644
      overwrite: true
      contents:
        local: appliance-mirrors.conf
"
fi

# --- Patch set-hostname.sh to wait for /etc/assisted/hostnames ---
cp "${SCRIPTDIR}/resources/set-hostname.sh" "${STAGING}/set-hostname.sh"
BU_FILES+="    - path: /usr/local/bin/set-hostname.sh
      mode: 0755
      overwrite: true
      contents:
        local: set-hostname.sh
"

# --- Override container signature policy ---
# The default policy.json requires GPG signatures for registry.redhat.io
# images, but the appliance mirror copy is unsigned.
POLICY_JSON="${STAGING}/appliance-policy.json"
cat > "${POLICY_JSON}" <<'POLICY'
{
    "default": [{"type": "insecureAcceptAnything"}],
    "transports": {
        "docker": {
            "registry.appliance.openshift.com:22625": [{"type": "insecureAcceptAnything"}],
            "registry.redhat.io": [{"type": "insecureAcceptAnything"}]
        },
        "docker-daemon": {
            "": [{"type": "insecureAcceptAnything"}]
        }
    }
}
POLICY
BU_FILES+="    - path: /etc/containers/policy.json
      mode: 0644
      overwrite: true
      contents:
        local: appliance-policy.json
"

# Add input here for BU_UNITS if needed.
# BU_UNITS+="..."

# --- Compile extras butane → ignition ---
EXTRAS_IGN="${TMP_DIR}/extras.ign"
if [[ -n "${BU_FILES}" || -n "${BU_UNITS}" ]]; then
    {
        echo "variant: fcos"
        echo "version: 1.5.0"
        if [[ -n "${SSH_PUB_KEY:-}" ]]; then
            echo "passwd:"
            echo "  users:"
            echo "    - name: core"
            echo "      ssh_authorized_keys:"
            echo "        - \"${SSH_PUB_KEY}\""
        fi
        if [[ -n "${BU_FILES}" ]]; then
            echo "storage:"
            echo "  files:"
            printf '%s' "${BU_FILES}"
        fi
        if [[ -n "${BU_UNITS}" ]]; then
            echo "systemd:"
            echo "  units:"
            printf '%s' "${BU_UNITS}"
        fi
    } > "${BU}"

    butane --raw --strict -d "${STAGING}" "${BU}" > "${EXTRAS_IGN}"
else
    echo '{"ignition":{"version":"3.4.0"}}' > "${EXTRAS_IGN}"
fi

# ============================================================
# Merge everything into the ISO
# ============================================================
echo "==> Merging ignition into appliance ISO..."

# Extract existing ISO ignition
sudo coreos-installer iso ignition show "${APPLIANCE_ISO}" > "${TMP_DIR}/original.ign" 2>/dev/null \
    || echo '{"ignition":{"version":"3.4.0"}}' > "${TMP_DIR}/original.ign"

# Merge: original + openperouter + extras
# Strip files/units from original that extras or openperouter override,
# to avoid duplicate path entries that ignition rejects.
jq -s '
    .[0] as $orig | .[1] as $ope | .[2] as $ext |
    (($ope.storage.files // []) + ($ext.storage.files // []) | map(.path)) as $overridePaths |
    (($ope.systemd.units // []) + ($ext.systemd.units // []) | map(.name)) as $overrideUnits |
    $orig |
    .storage = (.storage // {}) |
    .storage.files = (
        [(.storage.files // [])[] | select(.path as $p | $overridePaths | index($p) | not)] +
        ($ope.storage.files // []) + ($ext.storage.files // [])
    ) |
    .systemd = (.systemd // {}) |
    .systemd.units = (
        [(.systemd.units // [])[] | select(.name as $n | $overrideUnits | index($n) | not)] +
        ($ope.systemd.units // []) + ($ext.systemd.units // [])
    ) |
    if ($ext.passwd.users // [] | length) > 0 then
        .passwd = (.passwd // {}) |
        .passwd.users = ((.passwd.users // []) + ($ext.passwd.users // []))
    else . end
' "${TMP_DIR}/original.ign" "${TMP_DIR}/openperouter.ign" "${EXTRAS_IGN}" \
    > "${TMP_DIR}/merged.ign"

# Embed merged ignition into ISO
sudo coreos-installer iso ignition embed -f -i "${TMP_DIR}/merged.ign" "${APPLIANCE_ISO}"

echo "==> Embedded OpenPERouter ignition into appliance ISO"

# ============================================================
# Embed ignition hack agent
# ============================================================
if [[ -x "${SCRIPTDIR}/hackagent.sh" ]]; then
    "${SCRIPTDIR}/hackagent.sh" "${APPLIANCE_ISO}"
fi

echo "==> Done! Appliance ISO patched: ${APPLIANCE_ISO}"
