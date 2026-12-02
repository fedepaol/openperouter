#!/bin/bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
common_test_args="--nodelink-config=${SCRIPT_DIR}/nodelink.json \
  --frrk8s-namespace=openshift-frr-k8s --openperouter-namespace=openshift-openperouter"

# shellcheck source=./e2e-test-excludes.sh
source "${SCRIPT_DIR}/e2e-test-excludes.sh"

join() {
  local separator="$1"
  shift
  local IFS="$separator"
  echo "$*"
}

run_tests_hwemulation() {
  CONTAINER_RUNTIME=docker make qemu-e2etests \
    KUBECONFIG_PATH="$KUBECONFIG" \
    GINKGO_ARGS="--junit-report=junit_e2e.xml" \
    TEST_ARGS="$common_test_args --instrumented-nodes-label=node-role.kubernetes.io/worker="
}

run_tests_kernel() {
  local skip
  skip="$(join '|' "${EXCLUDE_ARRAY[@]}")"
  CONTAINER_RUNTIME=docker make e2etests \
    KUBECONFIG_PATH="$KUBECONFIG" \
    TEST_ARGS="$common_test_args" \
    GINKGO_ARGS="--junit-report=junit_e2e.xml --label-filter='!systemdmode' --skip='$skip'"
}

run_tests_grout_tap() {
  local skip
  skip="$(join '|' "${EXCLUDE_ARRAY[@]}")"
  CONTAINER_RUNTIME=docker make e2etests \
    KUBECONFIG_PATH="$KUBECONFIG" \
    TEST_ARGS="$common_test_args --groutmode" \
    GINKGO_ARGS="--junit-report=junit_e2e.xml --label-filter='!systemdmode && (grout-support || grout-only || operator-only)' --skip='$skip'"
}

echo "=== Run e2e tests ==="
cd "$SCRIPT_DIR/../.."

if [[ "${OPENPEROUTER_DATAPATH:-kernel}" == grout-sriov-emulated ]]; then
  run_tests_hwemulation
elif [[ "${OPENPEROUTER_DATAPATH:-kernel}" == grout ]]; then
  run_tests_grout_tap
else
  run_tests_kernel
fi
