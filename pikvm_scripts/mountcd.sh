#!/bin/bash
# Make the ISO at $1 the virtual CD through kvmd's mass-storage drive (MSD) and return once it
# is connected. kvmd downloads the image itself. Does not change the machine's power state.
#   MSD_CDROM=1 (default) presents a CD-ROM; 0 presents a flash drive (needed for ISOs larger
#   than the CD emulation of older kvmd releases accepts).
. "$(dirname "$0")/common.sh"

url="${1:?usage: mountcd.sh <iso-url>}"
case "$url" in http://*|https://*) ;; *) log_error "image URL must be http:// or https://"; exit 1 ;; esac
ff_lock "media-$BMC_ENDPOINT" || exit 1

name="${url%%\?*}"; name="${name%%#*}"; name="$(basename "$name" | tr -c 'A-Za-z0-9._\n-' '_')"
[ -n "$name" ] || { log_error "cannot work out a file name from $url"; exit 1; }

msd=$(kvmd GET /api/msd) || { rc=$?; log_error "cannot read the MSD state"; exit "$rc"; }
[ "$(jq -r '.result.enabled' <<<"$msd")" = true ] || { log_error "the mass-storage drive is not enabled on this KVM"; exit 1; }
connected=$(jq -r '.result.drive.connected' <<<"$msd")
current=$(jq -r '.result.drive.image.name // empty' <<<"$msd")
have_size=$(jq -r --arg n "$name" '.result.storage.images[$n] | select(.complete) | .size // empty' <<<"$msd")
want_size=$(curl -sILk --max-time 20 "$url" | tr -d '\r' | awk 'tolower($1)=="content-length:"{v=$2} END{print v}')

disconnect() { [ "$connected" = true ] && kvmd POST "/api/msd/set_connected?connected=0" >/dev/null; connected=false; }

if [ -n "$have_size" ] && { [ -z "$want_size" ] || [ "$want_size" = "$have_size" ]; }; then
  if [ "$current" = "$name" ] && [ "$connected" = true ]; then
    log_info "$name is already connected"
    exit 0
  fi
  log_info "$name is already on the KVM ($have_size bytes)"
else
  disconnect
  # A stale or partial image with this name has to go before the new download.
  jq -e --arg n "$name" '.result.storage.images[$n]' <<<"$msd" >/dev/null && kvmd POST "/api/msd/remove?image=$(urlenc "$name")" >/dev/null
  log_info "kvmd is downloading $url as $name"
  KVMD_TIMEOUT="${MEDIA_DOWNLOAD_TIMEOUT:-1700}" kvmd POST "/api/msd/write_remote?url=$(urlenc "$url")&image=$(urlenc "$name")&timeout=60" >/dev/null \
    || { log_error "download onto the KVM failed"; exit 1; }
fi

disconnect
kvmd POST "/api/msd/set_params?image=$(urlenc "$name")&cdrom=${MSD_CDROM:-1}" >/dev/null || { log_error "selecting $name failed"; exit 1; }
kvmd POST "/api/msd/set_connected?connected=1" >/dev/null || { log_error "connecting the drive failed"; exit 1; }
log_info "connected $name"
