#!/usr/bin/env bash
# Patch assisted-service.env with settings required by openperouter.
# Runs before assisted-service-pod.service.
#
# - ENABLE_VIRTUAL_INTERFACES=true: tells assisted-service to include virtual
#   interfaces (bridges, etc.) in its inventory, which is required for the
#   bridge IP to pass the belongs-to-machine-cidr validation.
#
# - DISABLED_HOST_VALIDATIONS=belongs-to-majority-group: the agent's
#   connectivity checker (assisted-installer-agent/src/connectivity_check/util.go)
#   only uses physical, bonding, or VLAN interfaces for outgoing L2 checks.
#   Bridge interfaces are explicitly excluded. When the machine network IP
#   lives on br0, arping is never performed on that subnet, so the
#   "belongs-to-majority-group" validation always fails.
#   ENABLE_VIRTUAL_INTERFACES only affects inventory reporting on the
#   assisted-service side — it has no effect on the agent-side connectivity
#   checker. Until the agent is patched to support bridge interfaces, we
#   must disable this validation.
#
# The env file is initially created by the appliance ignition, then
# overwritten by load-config-iso.sh when the config-image ISO is mounted.
# We wait for load-config-iso to finish (indicated by the service being
# active (exited) and by the main PID showing `code=exited, status=0/SUCCESS`)
# before injecting, to avoid being overwritten.

ENV_FILE="/usr/local/share/assisted-service/assisted-service.env"

echo "Waiting for load-config-iso to finish..."
LOAD_CONFIG_FINISHED=false
for _ in $(seq 1 60); do
    # Find the active load-config-iso instance and check if it completed
    UNIT=$(systemctl list-units 'load-config-iso@*' --no-legend --no-pager 2>/dev/null | awk '{print $1}' | head -1)
    if [ -z "${UNIT}" ]; then
        echo "Found no units matching 'load-config-iso@'"
        sleep 5
        continue
    fi
    STATUS=$(systemctl status --no-pager "${UNIT}" 2>&1)
    if ! echo "${STATUS}" | grep -q 'active (exited)'; then
        echo "Unit ${UNIT} is not yet in state active (exited)"
        sleep 5
        continue
    fi
    if ! echo "${STATUS}" | grep -q 'code=exited, status=0/SUCCESS'; then
        echo "Unit ${UNIT}'s process has not yet exited successfully"
        sleep 5
        continue
    fi
    echo "load-config-iso (${UNIT}) has completed."
    LOAD_CONFIG_FINISHED=true
    break
done
if ! ${LOAD_CONFIG_FINISHED}; then
    echo "WARNING: load-config-iso never completed."
    exit 1
fi

if [ ! -f "${ENV_FILE}" ]; then
    echo "ERROR: ${ENV_FILE} does not exist after waiting. Failing."
    exit 1
fi

if grep -q "^ENABLE_VIRTUAL_INTERFACES=" "${ENV_FILE}"; then
    echo "ENABLE_VIRTUAL_INTERFACES already set, updating."
    if sed -i 's/ENABLE_VIRTUAL_INTERFACES=.*/ENABLE_VIRTUAL_INTERFACES=true/' "${ENV_FILE}"; then
        echo "SUCCESS: ENABLE_VIRTUAL_INTERFACES injection complete."
    else
        echo "ERROR: Failed to replace ENABLE_VIRTUAL_INTERFACES in ${ENV_FILE}."
        exit 1
    fi
else
    echo "Injecting ENABLE_VIRTUAL_INTERFACES=true..."
    if echo "ENABLE_VIRTUAL_INTERFACES=true" >> "${ENV_FILE}"; then
        echo "SUCCESS: ENABLE_VIRTUAL_INTERFACES injection complete."
    else
        echo "ERROR: Failed to write ENABLE_VIRTUAL_INTERFACES to ${ENV_FILE}."
        exit 1
    fi
fi

if grep -q "^DISABLED_HOST_VALIDATIONS=" "${ENV_FILE}"; then
    echo "DISABLED_HOST_VALIDATIONS already set, updating."
    if sed -i 's/DISABLED_HOST_VALIDATIONS=.*/DISABLED_HOST_VALIDATIONS=belongs-to-majority-group/' "${ENV_FILE}"; then
        echo "SUCCESS: DISABLED_HOST_VALIDATIONS injection complete."
    else
        echo "ERROR: Failed to replace DISABLED_HOST_VALIDATIONS in ${ENV_FILE}."
        exit 1
    fi
else
    echo "Injecting DISABLED_HOST_VALIDATIONS=belongs-to-majority-group..."
    if echo "DISABLED_HOST_VALIDATIONS=belongs-to-majority-group" >> "${ENV_FILE}"; then
        echo "SUCCESS: DISABLED_HOST_VALIDATIONS injection complete."
    else
        echo "ERROR: Failed to write DISABLED_HOST_VALIDATIONS to ${ENV_FILE}."
        exit 1
    fi
fi

exit 0
