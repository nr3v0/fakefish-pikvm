#!/bin/bash
# Hard power off (ForceOff) and return once the machine reports Off. This is the fencing path,
# so without power control it fails: it must never pretend a machine is off.
. "$(dirname "$0")/common.sh"
machine_off || exit $?
wait_for_state Off "${POWER_WAIT_SECONDS:-30}"
