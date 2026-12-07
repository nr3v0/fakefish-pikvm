#!/bin/bash
# Disconnect the virtual drive. Succeeds if nothing is connected.
# MSD_REMOVE_ON_EJECT=true also deletes the image, to free the KVM's small storage.
. "$(dirname "$0")/common.sh"
ff_lock "media-$BMC_ENDPOINT" 120 || exit 1
msd=$(kvmd GET /api/msd) || exit $?
if [ "$(jq -r '.result.drive.connected' <<<"$msd")" = true ]; then
  kvmd POST "/api/msd/set_connected?connected=0" >/dev/null || exit $?
else
  log_info "nothing is connected"
fi
name=$(jq -r '.result.drive.image.name // empty' <<<"$msd")
if is_true "${MSD_REMOVE_ON_EJECT:-}" && [ -n "$name" ]; then
  kvmd POST "/api/msd/remove?image=$(urlenc "$name")" >/dev/null || log_error "could not remove $name"
fi
exit 0
