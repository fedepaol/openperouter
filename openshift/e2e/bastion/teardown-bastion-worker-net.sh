#!/usr/bin/env bash
# Remove underlay changes applied by configure-bastion-worker-net.sh.
#
# Env:
#   OPENPE_E2E_TEARDOWN_WORKER_NET — only the literal string "false" skips
#     (default: tear down). Any other value runs teardown.
#   OPENPE_E2E_WORKER_NET_IFACE_WAIT_SECS — seconds to wait for the NIC to
#     return to the host netns after Underlay CR cleanup (default: 60).
#   OPENPE_E2E_WORKER_NET_DEBUG_TIMEOUT — timeout(1) for oc debug (default: 120s).
#   KUBECONFIG — required for oc (normally set by e2e-bastion / caller).
#
# Ownership-aware: removes only addresses / vlan links / labels this run added
# (see worker-net.json via worker-net-state.go).
#
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
STATE_DIR="${SCRIPT_DIR}/.e2e-bastion-state"
STATE_FILE="${STATE_DIR}/worker-net.json"
LEGACY_STATE="${STATE_DIR}/worker-net.state"
HOST_REMOVE="${SCRIPT_DIR}/remove-underlay-vlan-on-host.sh"
STATE_GO="${SCRIPT_DIR}/worker-net-state.go"

TEARDOWN="${OPENPE_E2E_TEARDOWN_WORKER_NET:-true}"
IFACE_WAIT_SECS="${OPENPE_E2E_WORKER_NET_IFACE_WAIT_SECS:-60}"

echo "=== teardown-bastion-worker-net ==="
echo "  OPENPE_E2E_TEARDOWN_WORKER_NET=${TEARDOWN}"

if [[ "${TEARDOWN}" == "false" ]]; then
  echo "Skipping worker underlay IP teardown"
  exit 0
fi

if [[ ! -f "${STATE_FILE}" ]]; then
  if [[ -f "${LEGACY_STATE}" ]]; then
    echo "ERROR: found legacy ${LEGACY_STATE}; re-run configure-bastion-worker-net.sh" >&2
    exit 1
  fi
  echo "No state at ${STATE_FILE}; nothing to remove"
  exit 0
fi

if [[ ! -f "${HOST_REMOVE}" ]]; then
  echo "ERROR: missing host script ${HOST_REMOVE}" >&2
  exit 1
fi

if [[ ! -f "${STATE_GO}" ]]; then
  echo "ERROR: missing ${STATE_GO}" >&2
  exit 1
fi

if ! command -v go >/dev/null 2>&1; then
  echo "ERROR: go is required to read worker-net state" >&2
  exit 1
fi

# shellcheck source=./bastion-run-host-script.sh
source "${SCRIPT_DIR}/bastion-run-host-script.sh"

mapfile -t ADDR_LINES < <(go run "${STATE_GO}" list-addrs -file "${STATE_FILE}")
mapfile -t LABEL_LINES < <(go run "${STATE_GO}" list-labels -file "${STATE_FILE}")

if [[ ${#ADDR_LINES[@]} -eq 0 && ${#LABEL_LINES[@]} -eq 0 ]]; then
  echo "ERROR: ${STATE_FILE} has no addr/label entries — keeping file" >&2
  exit 1
fi

FAILED=0

for line in "${ADDR_LINES[@]+"${ADDR_LINES[@]}"}"; do
  [[ -z "${line}" ]] && continue
  IFS='|' read -r node iface ip plen created_link added_address <<<"${line}"
  echo "  addr ${node}: ${iface} ${ip}/${plen} (createdLink=${created_link} addedAddress=${added_address})"
  if [[ "${added_address}" != "1" && "${created_link}" != "1" ]]; then
    echo "  skip ${node}/${iface}: nothing owned by this run"
    continue
  fi
  if ! run_host_script "${node}" "${HOST_REMOVE}" \
    "${iface}" "${ip}" "${plen}" "${created_link}" "${added_address}" "${IFACE_WAIT_SECS}"; then
    echo "ERROR: teardown failed on ${node}/${iface}" >&2
    FAILED=1
  fi
done

for line in "${LABEL_LINES[@]+"${LABEL_LINES[@]}"}"; do
  [[ -z "${line}" ]] && continue
  IFS='|' read -r node label_key owned <<<"${line}"
  if [[ "${owned}" != "1" ]]; then
    echo "  label ${node}: ${label_key} pre-existed; leaving"
    continue
  fi
  echo "  label ${node}: remove ${label_key} (added by this run)"
  if ! oc label node "${node}" "${label_key}-" 2>/dev/null; then
    echo "ERROR: failed to remove label ${label_key} from ${node}" >&2
    FAILED=1
  fi
done

if [[ "${FAILED}" -eq 0 ]]; then
  rm -f "${STATE_FILE}"
  echo "=== teardown-bastion-worker-net complete ==="
else
  echo "ERROR: worker underlay teardown incomplete; state kept at ${STATE_FILE}" >&2
  exit 1
fi
