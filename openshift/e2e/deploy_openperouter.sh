#!/usr/bin/env bash

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
namespace=openshift-openperouter

# Set the requested environment variables in the CSV operator deployment.
set_csv_operator_env() (
  local grout_emulated_vfs="$1" grout_test_mode="$2"
  local grout_tap_underlay="$3" grout_max_mtu="$4"
  jq '
    (.spec.install.spec.deployments[]
      | select(.name == "operator")
      | .spec.template.spec.containers[]
      | select(.name == "operator")
      | .env
    ) |= (
      map(
        if .name == "GROUT_EMULATED_VFS" then
          .value = $GROUT_EMULATED_VFS
        elif .name == "GROUT_TEST_MODE" then
          .value = $GROUT_TEST_MODE
        elif .name == "GROUT_TAP_UNDERLAY" then
          .value = $GROUT_TAP_UNDERLAY
        elif .name == "GROUT_MAX_MTU" then
          .value = $GROUT_MAX_MTU
        else
          .
        end
      )
    )
  ' \
    --arg GROUT_EMULATED_VFS "$grout_emulated_vfs" \
    --arg GROUT_TEST_MODE "$grout_test_mode" \
    --arg GROUT_TAP_UNDERLAY "$grout_tap_underlay" \
    --arg GROUT_MAX_MTU "$grout_max_mtu"
)

# Force the CSV webhook deployment to use the Grout datapath.
force_csv_webhook_grout() (
  jq '
    # TODO: Configure the webhook datapath upstream and remove this override.
    (.spec.install.spec.deployments[]
       | select(.name == "webhook")
       | .spec.template.spec.containers[]
       | select(.name == "webhook")
       | .args) |= [
         "--loglevel=debug",
         "--namespace=$(NAMESPACE)",
         "--datapath=grout"
       ]
  '
)

# Update the live CSV with the named CSV patches and replace it in Kubernetes.
patch_csv() (
  local grout_emulated_vfs="$1" grout_test_mode="$2"
  local grout_tap_underlay="$3" grout_max_mtu="$4"
  local csv_name csv_file
  csv_name=$(oc get csv -n "$namespace" -o jsonpath='{.items[0].metadata.name}')
  csv_file=$(mktemp)
  trap 'rm -f "$csv_file"' EXIT
  oc get csv "$csv_name" -n "$namespace" -o json |
    set_csv_operator_env "$grout_emulated_vfs" "$grout_test_mode" "$grout_tap_underlay" "$grout_max_mtu" |
    force_csv_webhook_grout > "$csv_file"
  oc replace -f "$csv_file"
)

deployment=kernel
if [[ "${OPENPEROUTER_DATAPATH:-kernel}" == grout-sriov-emulated ]]; then
  deployment=hwemulation
  patch_csv true false false 0
elif [[ "${OPENPEROUTER_DATAPATH:-kernel}" == grout ]]; then
  deployment=grout-tap
  patch_csv false true true 9500
fi

oc apply -n "$namespace" -f "$SCRIPT_DIR/deployments/$deployment.yaml"

for ds in controller router; do
  echo "Waiting for daemonset $ds to be created..."
  oc wait --for=create daemonset/"$ds" -n "$namespace" --timeout=300s
done

# Wait for a setting from the updated operator before checking rollout.
controller='{.spec.template.spec.containers[?(@.name=="controller")]'
case "$deployment" in
  kernel)
    # Kernel uses the controller defaults and has no mode-specific flag to wait for.
    ;;
  hwemulation)
    oc wait daemonset/controller -n "$namespace" --timeout=300s \
      --for="jsonpath=${controller}.env[?(@.name=='TEST_FLAG_DO_NOT_USE_EMULATED_SRIOV_VFS')].value}=true"
    ;;
  grout-tap)
    oc wait daemonset/controller -n "$namespace" --timeout=300s \
      --for="jsonpath=${controller}.args[?(@=='--grout-tap-underlay')]}=--grout-tap-underlay"
    ;;
esac

rollout_targets=(daemonset/controller daemonset/router)
if [[ "$deployment" != kernel ]]; then
  # Grout-only resources need the webhook's Grout validator.
  rollout_targets+=(deployment/webhook)
fi

for target in "${rollout_targets[@]}"; do
  oc rollout status "$target" -n "$namespace" --timeout=300s
done

echo "=== Deploy verification ==="
oc get pods -n openshift-openperouter -o wide
oc get daemonset -n openshift-openperouter

# Verify all pods are Running and Ready
NOT_READY=$(oc get pods -n openshift-openperouter --no-headers | grep -v "Completed" | grep -v "1/1\|2/2\|3/3\|4/4\|5/5" || true)
if [ -n "$NOT_READY" ]; then
  echo "ERROR: Some pods are not fully ready:"
  echo "$NOT_READY"
  exit 1
fi

echo "All openperouter pods are running and ready"
