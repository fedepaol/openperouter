#!/usr/bin/env bash

set -euo pipefail

operator_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
csv="${1:-$operator_dir/bundle/manifests/openperouter-operator.clusterserviceversion.yaml}"
export NETWORKPOLICY_RBAC="${2:-$operator_dir/bundle/overlay/networkpolicy_rbac.in.yaml}"

# Fail if a downstream patch target disappeared from the generated CSV.
for service_account in operator controller perouter; do
  SERVICE_ACCOUNT="$service_account" yq -e \
    '.spec.install.spec.permissions[] | select(.serviceAccountName == strenv(SERVICE_ACCOUNT))' "$csv" > /dev/null
done
yq -e '.spec.install.spec.deployments[].spec.template.spec.containers[].env[]
       | select(.name == "GROUT_IMAGE")' "$csv" > /dev/null

yq -i '
  .metadata.annotations *= {
    "createdAt": "2026-11-19T09:08:25Z",
    "features.operators.openshift.io/csi": "false",
    "features.operators.openshift.io/disconnected": "true",
    "features.operators.openshift.io/fips-compliant": "true",
    "features.operators.openshift.io/proxy-aware": "false",
    "features.operators.openshift.io/tls-profiles": "false",
    "features.operators.openshift.io/token-auth-aws": "false",
    "features.operators.openshift.io/token-auth-azure": "false",
    "features.operators.openshift.io/token-auth-gcp": "false",
    "operators.openshift.io/valid-subscription": "[\"OpenShift Container Platform\", \"OpenShift Platform Plus\"]"
  }
' "$csv"

yq -i '
  (.spec.install.spec.permissions[] | select(.serviceAccountName == "operator") | .rules) |=
      ((. + load(strenv(NETWORKPOLICY_RBAC))) | unique)
' "$csv"

# OLM needs the same namespace-scoped SCC grants as config/rbac/privileged_scc.yaml.
yq -i '
  (.spec.install.spec.permissions[]
      | select(.serviceAccountName == "controller" or .serviceAccountName == "perouter") | .rules) |=
      (([{
        "apiGroups": ["security.openshift.io"],
        "resourceNames": ["privileged"],
        "resources": ["securitycontextconstraints"],
        "verbs": ["use"]
      }] + .) | unique)
' "$csv"

# Normalize GROUT_IMAGE before pinning so the -grout suffix cannot end up after a digest.
yq -i '
  (.spec.install.spec.deployments[].spec.template.spec.containers[].env[]
      | select(.name == "GROUT_IMAGE")).value = "quay.io/openperouter/router:main"
' "$csv"
