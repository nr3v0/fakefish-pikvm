#!/bin/bash
# Ask the OS to shut down: a short power-button press, which only ATX wiring can do.
. "$(dirname "$0")/common.sh"
if [ "$POWER_BACKEND" = atx ]; then
  kvmd POST "/api/atx/power?action=off" >/dev/null
else
  log_error "GracefulShutdown is not supported with POWER_BACKEND=$POWER_BACKEND"
  exit 1
fi
