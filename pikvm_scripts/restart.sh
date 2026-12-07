#!/bin/bash
# Hard restart whether the machine is on or off.
. "$(dirname "$0")/common.sh"
machine_cycle || exit $?
wait_for_state On "${POWER_WAIT_SECONDS:-30}" || exit 1
bootonce_after_poweron
