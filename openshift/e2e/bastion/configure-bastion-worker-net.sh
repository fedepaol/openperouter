#!/usr/bin/env bash
# Apply underlay IPs on selected worker nodes for bastion e2e.
# Addresses come from nodelink.json; ifaces from OPENPE_UNDERLAY_IFACE{,2}.
#
# Both underlay NICs are required (tagged parent.VID, e.g. ens1f0.173).
#
# Idempotency is clean + create: delete the VLAN if present, recreate it, add
# the planned IPv4. Parent NICs are never mutated (must be UP, unmanaged, no IPv4).
#
# Ownership is recorded in .e2e-bastion-state/worker-net.json by worker-net-state.go.
#
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
NODELINK="${SCRIPT_DIR}/nodelink.json"
STATE_DIR="${SCRIPT_DIR}/.e2e-bastion-state"
STATE_FILE="${STATE_DIR}/worker-net.json"
HOST_APPLY="${SCRIPT_DIR}/apply-underlay-vlan-on-host.sh"
APPLY_LINES_GO="${SCRIPT_DIR}/nodelink-apply-lines.go"
APPLY_LINES_TMPL="${SCRIPT_DIR}/nodelink-apply-lines.tmpl"
STATE_GO="${SCRIPT_DIR}/worker-net-state.go"
LABEL_KEY="e2e.openperouter.io/underlay"

if [[ ! -f "${NODELINK}" ]]; then
  echo "ERROR: ${NODELINK} missing — run setup-clab-bastion.sh / deploy-bastion first" >&2
  exit 1
fi

if ! command -v go >/dev/null 2>&1; then
  echo "ERROR: go is required for nodelink/state helpers" >&2
  exit 1
fi

if [[ ! -f "${APPLY_LINES_GO}" || ! -f "${APPLY_LINES_TMPL}" ]]; then
  echo "ERROR: missing ${APPLY_LINES_GO} or ${APPLY_LINES_TMPL}" >&2
  exit 1
fi

if [[ ! -f "${STATE_GO}" ]]; then
  echo "ERROR: missing ${STATE_GO}" >&2
  exit 1
fi

if ! oc get ns openshift-openperouter >/dev/null 2>&1; then
  echo "ERROR: OpenPE namespace openshift-openperouter not found" >&2
  exit 1
fi

if [[ -z "${OPENPE_UNDERLAY_IFACE:-}" || -z "${OPENPE_UNDERLAY_IFACE2:-}" ]]; then
  echo "ERROR: bastion requires OPENPE_UNDERLAY_IFACE and OPENPE_UNDERLAY_IFACE2" >&2
  echo "  e.g. ens1f0.177 and ens1f1.178 — setup-clab does not rename worker NICs" >&2
  exit 1
fi

if [[ ! -f "${HOST_APPLY}" ]]; then
  echo "ERROR: missing host script ${HOST_APPLY}" >&2
  exit 1
fi

echo "=== configure-bastion-worker-net ==="
echo "  namespace=openshift-openperouter"
echo "  nodelink=${NODELINK}"
echo "  OPENPE_UNDERLAY_IFACE=${OPENPE_UNDERLAY_IFACE}"
echo "  OPENPE_UNDERLAY_IFACE2=${OPENPE_UNDERLAY_IFACE2}"

# shellcheck source=./bastion-run-host-script.sh
source "${SCRIPT_DIR}/bastion-run-host-script.sh"

state_cmd() {
  go run "${STATE_GO}" "$@"
}

# iface must be parent.VID (e.g. ens1f0.177). Prints "parent vid" on stdout.
parse_vlan_iface() {
  local iface="$1"
  case "${iface}" in
    *.[0-9]*)
      printf '%s %s\n' "${iface%.*}" "${iface##*.}"
      ;;
    *)
      echo "ERROR: underlay iface ${iface} must be parent.VID (vlan)" >&2
      return 1
      ;;
  esac
}

apply_underlay_clean_create() {
  local node="$1" iface="$2" ip="$3" plen="$4"
  local parent="" vid="" planned="${ip}/${plen}"

  read -r parent vid < <(parse_vlan_iface "${iface}")

  echo "  ${node}: clean+create ${iface}=${planned} (parent ${parent} vid ${vid})"
  run_host_script "${node}" "${HOST_APPLY}" "${parent}" "${iface}" "${vid}" "${planned}"
  state_cmd add-addr -file "${STATE_FILE}" \
    -node "${node}" -iface "${iface}" -ip "${ip}" -plen "${plen}"
}

ensure_underlay_label() {
  local node="$1"
  echo "  ${node}: label ${LABEL_KEY}=true"
  oc label node "${node}" "${LABEL_KEY}=true" --overwrite
  state_cmd add-label -file "${STATE_FILE}" -node "${node}" -label-key "${LABEL_KEY}"
}

mkdir -p "${STATE_DIR}"

mapfile -t APPLY_LINES < <(
  go run "${APPLY_LINES_GO}" \
    -nodelink "${NODELINK}" \
    -iface1 "${OPENPE_UNDERLAY_IFACE}" \
    -iface2 "${OPENPE_UNDERLAY_IFACE2}" \
    -template "${APPLY_LINES_TMPL}"
)

if [[ ${#APPLY_LINES[@]} -eq 0 ]]; then
  echo "ERROR: no underlay addresses derived from nodelink.json" >&2
  exit 1
fi

state_cmd init -file "${STATE_FILE}" \
  -label-key "${LABEL_KEY}" \
  -iface1 "${OPENPE_UNDERLAY_IFACE}" \
  -iface2 "${OPENPE_UNDERLAY_IFACE2}"
echo "Initialized ${STATE_FILE}"

declare -A LABEL_DONE=()

for line in "${APPLY_LINES[@]}"; do
  IFS='|' read -r node iface ip plen <<<"${line}"
  apply_underlay_clean_create "${node}" "${iface}" "${ip}" "${plen}"
  if [[ -z "${LABEL_DONE[${node}]:-}" ]]; then
    ensure_underlay_label "${node}"
    LABEL_DONE["${node}"]=1
  fi
done

echo "=== configure-bastion-worker-net complete ==="
