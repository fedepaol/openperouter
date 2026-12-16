#!/bin/bash

set -euo pipefail

SCRIPTDIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

CONTAINER_RUNTIME="podman" # Note: Only supported and tested runtime.
DNSMASQ_IMAGE="${DNSMASQ_IMAGE:-localhost/dnsmasq:1.00}"

pushd "${SCRIPTDIR}"

"${CONTAINER_RUNTIME}" build -t "${DNSMASQ_IMAGE}" -f Dockerfile.dnsmasq .

popd
