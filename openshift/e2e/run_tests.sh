#!/bin/bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# Temporary alias for validation with the existing Grout CI job.
if [[ "${OPENPEROUTER_DATAPATH:-}" == grout ]]; then
  export OPENPEROUTER_DATAPATH=grout-sriov-emulated
fi
common_test_args="--nodelink-config=${SCRIPT_DIR}/nodelink.json \
  --frrk8s-namespace=openshift-frr-k8s --openperouter-namespace=openshift-openperouter"

# Tests currently incompatible with the downstream setup.
excluded_tests=(
  'Routes.between.bgp.and.the.fabric.underlay.address.family.Unnumbered'
  'DHCP.underlay.lifecycle.removes.the.DHCP.interfaces.when.the.underlay.is.deleted'
  'reflects.type-2.routes.between.client.nodes.via.the.route.reflector'
  'assigns.each.underlay.port.a.unique.IPv6.link-local'
)

run_tests_hwemulation() {
  CONTAINER_RUNTIME=docker make qemu-e2etests \
    KUBECONFIG_PATH="$KUBECONFIG" \
    GINKGO_ARGS="--junit-report=junit_e2e.xml --output-dir=${KIND_EXPORT_LOGS:-/tmp/kind_logs}" \
    TEST_ARGS="$common_test_args --instrumented-nodes-label=node-role.kubernetes.io/worker="
}

run_tests_kernel() {
  local skip
  skip=$(IFS='|'; echo "${excluded_tests[*]}")
  CONTAINER_RUNTIME=docker make e2etests \
    KUBECONFIG_PATH="$KUBECONFIG" \
    TEST_ARGS="$common_test_args" \
    GINKGO_ARGS="--junit-report=junit_e2e.xml --label-filter='!systemdmode' --skip='$skip'"
}

run_tests_grout_tap() {
  local skip
  skip=$(IFS='|'; echo "${excluded_tests[*]}")
  CONTAINER_RUNTIME=docker make e2etests \
    KUBECONFIG_PATH="$KUBECONFIG" \
    TEST_ARGS="$common_test_args --groutmode" \
    GINKGO_ARGS="--junit-report=junit_e2e.xml --label-filter='!systemdmode && (grout-support || grout-only)' --skip='$skip'"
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
