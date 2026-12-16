#!/usr/bin/env bash
set -euo pipefail

ISO_DIR=/run/media/iso
REGISTRY_DATA_DIR=/var/lib/iri-registry

# The name must NOT start with "agent"
DEV_NAME=ocp-registry-data
MNT_DIR=/mnt/agentdata
DATA_FILES=${ISO_DIR}/registry/data*

verify_registry_data_readable() {
    if mountpoint -q "${MNT_DIR}" 2>/dev/null || [[ -L "${MNT_DIR}" ]]; then
        :
    else
        echo "ERROR: ${MNT_DIR} is not a mount point or symlink to registry data after agent data setup." >&2
        exit 1
    fi
}

create_data_device() {
    local LOOP_SIZES=()
    local FILE DEVICE
    for FILE in ${DATA_FILES}
    do
        DEVICE=$(losetup --find --show --read-only "${FILE}")
        LOOP_SIZES+=("${DEVICE}")
    done

    local START=0
    local SIZE
    (
        for DEVICE in "${LOOP_SIZES[@]}"; do
            SIZE=$(blockdev --getsz "${DEVICE}")
            echo "${START} ${SIZE} linear ${DEVICE} 0"
            START=$((START + SIZE))
        done
    ) | dmsetup create "${DEV_NAME}"
}

wait_for_iso_mount() {
    while ! mountpoint -q "${ISO_DIR}"; do
        echo "Waiting for ${ISO_DIR} to be fully mounted..."
        sleep 5
    done
}

mkdir -p "${MNT_DIR}"

wait_for_iso_mount

if ! dmsetup info "${DEV_NAME}" > /dev/null 2>&1; then
    create_data_device
fi

if ! mountpoint -q "${MNT_DIR}"; then
    mount -o ro "/dev/mapper/${DEV_NAME}" "${MNT_DIR}"
fi

verify_registry_data_readable
