#!/bin/bash
# Prints the image kvmd has connected as the virtual drive, or nothing if none is connected.
# FakeFish runs this for GET VirtualMedia/Cd, so the answer survives a container restart.
. "$(dirname "$0")/common.sh"
msd=$(kvmd GET /api/msd) || exit $?
jq -r 'if .result.drive.connected then (.result.drive.image.name // "connected") else empty end' <<<"$msd"
