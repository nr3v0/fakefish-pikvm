#!/bin/bash
# Power on and return once the machine reports On. No-op if it is already on.
. "$(dirname "$0")/common.sh"
if [ "$(power_status)" = On ]; then
  log_info "machine behind $BMC_ENDPOINT is already on"
  exit 0
fi
machine_on || exit $?
wait_for_state On "${POWER_WAIT_SECONDS:-30}" || exit 1
bootonce_after_poweron
