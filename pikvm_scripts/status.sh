#!/bin/bash
# Prints On or Off. Non-zero exit if it cannot tell.
# With POWER_BACKEND=none (the default) this is a guess from STATUS_PROBE, not a measurement.
. "$(dirname "$0")/common.sh"
power_status
