#!/bin/sh
set -eu

script_dir=$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd)
operator_dir=$(CDPATH='' cd -- "$script_dir/../operator" && pwd)
export PATH="$operator_dir/../bin:$PATH"
csv_name=openperouter-operator.clusterserviceversion.yaml
csv=${1:-"$operator_dir/bundle/openshift/$csv_name"}
version=$(yq -e '.spec.version' "$operator_dir/bundle/manifests/$csv_name")
work_dir=$(mktemp -d)
trap 'rm -rf "$work_dir"' EXIT

cp "$operator_dir/PROJECT" "$work_dir/"
kustomize build "$operator_dir/config/openshift" > "$work_dir/input.yaml"
(
    cd "$work_dir"
    cat input.yaml | operator-sdk generate bundle --manifests --version "$version" \
        --extra-service-accounts controller,perouter --package openperouter-operator
)
mkdir -p "$(dirname -- "$csv")"
cp "$work_dir/bundle/manifests/$csv_name" "$csv"
