#!/usr/bin/env bash

print_usage() {
  echo "Usage: sudo ${0} <appliance.iso> <config-image.iso>" >&2
}

print_step() {
  echo "============================================="
  echo "${1}"
  echo "============================================="
}

print_success() {
  local BOLD_GREEN
  local COLOR_OFF
  BOLD_GREEN=""
  COLOR_OFF=""
  if [[ -t 1 && -z "${NO_COLOR:-}" ]]; then
    BOLD_GREEN='\033[1;32m'
    COLOR_OFF='\033[0m'
  fi
  echo -e "${BOLD_GREEN}${1}${COLOR_OFF}"
}

print_fatal() {
  local BOLD_RED
  local COLOR_OFF
  BOLD_RED=""
  COLOR_OFF=""
  if [[ -t 2 && -z "${NO_COLOR:-}" ]]; then
    BOLD_RED='\033[1;31m'
    COLOR_OFF='\033[0m'
  fi
  echo -e "${0##*/}: ${BOLD_RED}${1}${COLOR_OFF}" >&2
  exit 1
}

print_interfaces() {
  echo "  VM interface:"
  echo "    Bridge: ${VM_BRIDGE}"

  echo "  Host interface:"
  echo "    Bridge: ${HOST_BRIDGE}"
}

# generate_iptables_rules returns a list of iptables rules in JSON format. Note that the rules
# must be printed in iptables-save compatible ways for cleanup to work, meaning that the order
# and syntax must exactly match that of iptables-save.
generate_iptables_rules() {
  cat <<'EOF'
[
  {"table": "filter", "chain": "FORWARD", "rule": "-s 192.168.110.0/24 -i opelabh-br -j ACCEPT"},
  {"table": "filter", "chain": "FORWARD", "rule": "-s 192.168.123.0/24 -i opelabh-br -j ACCEPT"},
  {"table": "filter", "chain": "FORWARD", "rule": "-s 10.10.20.1/32 -i opelabh-br -j ACCEPT"},
  {"table": "filter", "chain": "FORWARD", "rule": "-d 192.168.110.0/24 -o opelabh-br -m conntrack --ctstate RELATED,ESTABLISHED -j ACCEPT"},
  {"table": "filter", "chain": "FORWARD", "rule": "-d 192.168.123.0/24 -o opelabh-br -m conntrack --ctstate RELATED,ESTABLISHED -j ACCEPT"},
  {"table": "filter", "chain": "FORWARD", "rule": "-d 10.10.20.1/32 -o opelabh-br -m conntrack --ctstate RELATED,ESTABLISHED -j ACCEPT"},
  {"table": "nat", "chain": "POSTROUTING", "rule": "-s 192.168.110.0/24 -j MASQUERADE"},
  {"table": "nat", "chain": "POSTROUTING", "rule": "-s 192.168.123.0/24 -j MASQUERADE"},
  {"table": "nat", "chain": "POSTROUTING", "rule": "-s 10.10.20.1/32 -j MASQUERADE"}
]
EOF
}

iptables_rules_up() {
  local IPTABLES_RULES
  local TABLE
  local CHAIN
  local RULE
  local CMD

  IPTABLES_RULES="$(generate_iptables_rules)"

  echo "${IPTABLES_RULES}" | jq -c '.[]' | while read ITEM; do
    TABLE=$(echo "${ITEM}" | jq -r -c '.table')
    CHAIN=$(echo "${ITEM}" | jq -r -c '.chain')
    RULE=$(echo "${ITEM}" | jq -r -c '.rule')
    CMD="iptables -t ${TABLE} -I ${CHAIN} ${RULE}"
    echo "Running iptables command: ${CMD}"
    ${CMD}
  done
}

iptables_rules_down() {
  local MAX_ITERATIONS
  local IPTABLES_RULES
  local TABLE
  local CHAIN
  local RULE
  local i
  local CMD

  MAX_ITERATIONS=100
  IPTABLES_RULES="$(generate_iptables_rules)"

  echo "${IPTABLES_RULES}" | jq -c '.[]' | while read ITEM; do
    TABLE=$(echo "${ITEM}" | jq -r -c '.table')
    CHAIN=$(echo "${ITEM}" | jq -r -c '.chain')
    RULE=$(echo "${ITEM}" | jq -r -c '.rule')
    i=0
    while iptables-save -t "${TABLE}" | grep -- "${CHAIN}" | grep -q -- "${RULE}"; do
      if [[ i -ge ${MAX_ITERATIONS} ]]; then
        print_fatal "Couldn't delete iptables rules - hit MAX_ITERATIONS (${MAX_ITERATIONS})"
      fi
      CMD="iptables -t ${TABLE} -D ${CHAIN} ${RULE}"
      echo "Running iptables command: ${CMD}"
      ${CMD} || true
      i=$((i+1))
    done
  done
}
