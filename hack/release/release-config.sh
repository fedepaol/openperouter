#!/usr/bin/env bash

configure_release_destinations() {
    local repository=$1
    local owner=${repository%%/*}
    local docs_name

    if [[ $repository == openperouter/openperouter ]]; then
        RELEASE_IMAGE_NAMESPACE=${RELEASE_IMAGE_NAMESPACE:-quay.io/openperouter}
        RELEASE_DOCS_REPOSITORY=${RELEASE_DOCS_REPOSITORY:-openperouter/openperouter.github.io}
        RELEASE_DOCS_BASE_URL=${RELEASE_DOCS_BASE_URL:-https://openperouter.github.io/}
    fi

    if [[ ! ${RELEASE_IMAGE_NAMESPACE:-} =~ ^quay\.io/[a-z0-9_-]+$ ||
        ! ${RELEASE_DOCS_REPOSITORY:-} =~ ^[A-Za-z0-9-]+/[A-Za-z0-9_.-]+$ ||
        ! ${RELEASE_DOCS_BASE_URL:-} =~ ^https://[a-zA-Z0-9.-]+(/[A-Za-z0-9_.-]+)*/?$ ]]; then
        echo "Configure RELEASE_IMAGE_NAMESPACE, RELEASE_DOCS_REPOSITORY and RELEASE_DOCS_BASE_URL." >&2
        return 1
    fi

    if [[ $repository != openperouter/openperouter ]]; then
        docs_name=${RELEASE_DOCS_REPOSITORY#*/}
        if [[ $RELEASE_IMAGE_NAMESPACE == quay.io/openperouter ||
            ${RELEASE_DOCS_REPOSITORY,,} != "${owner,,}/"* ||
            ${RELEASE_DOCS_REPOSITORY,,} == "${repository,,}" ||
            ${docs_name,,} == *.github.io ||
            ${RELEASE_DOCS_BASE_URL,,} != "https://${owner,,}.github.io/${docs_name,,}" &&
            ${RELEASE_DOCS_BASE_URL,,} != "https://${owner,,}.github.io/${docs_name,,}/" ]]; then
            echo "Fork releases require a separate Quay namespace and an owner-matched, dedicated Pages project repository." >&2
            return 1
        fi
    fi
    RELEASE_DOCS_BASE_URL="${RELEASE_DOCS_BASE_URL%/}/"
    export RELEASE_IMAGE_NAMESPACE RELEASE_DOCS_REPOSITORY RELEASE_DOCS_BASE_URL
}
