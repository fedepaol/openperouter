#!/bin/sh
set -eu

script_dir=$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd)
csv="$script_dir/../operator/bundle/openshift/openperouter-operator.clusterserviceversion.yaml"
work_dir=$(mktemp -d)
trap 'rm -rf "$work_dir"' EXIT

"$script_dir/generate_bundle.sh" "$work_dir/generated.csv"
sed '/^    createdAt: /d' "$csv" > "$work_dir/checked-in"
sed '/^    createdAt: /d' "$work_dir/generated.csv" > "$work_dir/generated"

if diff -u --label "checked-in OpenShift CSV" --label "regenerated OpenShift CSV" \
    "$work_dir/checked-in" "$work_dir/generated"; then
    exit 0
fi

echo "Run openshift/generate_bundle.sh to update the OpenShift CSV." >&2
exit 1
