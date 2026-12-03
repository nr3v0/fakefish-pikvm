#!/bin/bash
# Hard restart whether the machine is on or off.
. "$(dirname "$0")/common.sh"
machine_cycle || exit 1
wait_for_state On "${POWER_WAIT_SECONDS:-30}" || exit 1
bootonce_after_poweron
