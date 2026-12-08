#!/bin/bash
# Shared helper for the FakeFish PiKVM / BliKVM provider. Both run kvmd, so one provider covers
# both. FakeFish exports BMC_ENDPOINT (--remote-bmc: the KVM address) and BMC_USERNAME /
# BMC_PASSWORD (the caller's Basic Auth), which kvmd itself checks.
set -o pipefail
: "${BMC_ENDPOINT:?BMC_ENDPOINT not set}" "${BMC_USERNAME:?BMC_USERNAME not set}"
. "${FAKEFISH_LIB:-/opt/fakefish/lib/fakefish-lib.sh}"

case "$BMC_ENDPOINT" in *://*) KVMD_BASE="${BMC_ENDPOINT%/}" ;; *) KVMD_BASE="https://$BMC_ENDPOINT" ;; esac

# kvmd METHOD PATH [curl options]: one API call, JSON on stdout. Credentials go to curl on
# stdin as a config file, so they never appear in the process list.
# Exit code 3 means kvmd rejected the user name or password (401 or 403): FakeFish answers 401.
kvmd() {
  local method=$1 path=$2; shift 2
  local u=${BMC_USERNAME//\\/\\\\} p=${BMC_PASSWORD//\\/\\\\} out rc http
  out=$(printf 'header = "X-KVMD-User: %s"\nheader = "X-KVMD-Passwd: %s"\n' "${u//\"/\\\"}" "${p//\"/\\\"}" |
    curl -K - -sS -k --fail-with-body --max-time "${KVMD_TIMEOUT:-20}" -X "$method" -w '\n%{http_code}' "$@" "$KVMD_BASE$path")
  rc=$?
  http=${out##*$'\n'}
  [ "$out" = "$http" ] || printf '%s\n' "${out%$'\n'*}"
  case "$http" in 401|403) log_error "kvmd on $BMC_ENDPOINT rejected the credentials (HTTP $http)"; return "$FF_AUTH_EXIT" ;; esac
  return "$rc"
}
urlenc() { jq -rn --arg v "$1" '$v|@uri'; }

# POWER_BACKEND: none  no power wiring (default: the PiKVMs and BliKVMs here have none);
#                      PowerState comes from STATUS_PROBE and Reset fails with a clear message
#                pdu   a UniFi PDU outlet (unifi-pdu in the core; variables in the README)
#                atx   kvmd's ATX buttons and power LED, if the header ever gets wired
POWER_BACKEND="${POWER_BACKEND:-none}"

power_status() {
  case "$POWER_BACKEND" in
    none) probe_status ;;
    pdu)  pdu status ;;
    atx)  kvmd GET /api/atx | jq -er 'if .result.leds.power then "On" else "Off" end' ;;
    *) log_error "unsupported POWER_BACKEND '$POWER_BACKEND' (none, pdu or atx)"; return 1 ;;
  esac
}
machine_on() {
  case "$POWER_BACKEND" in
    none) no_power_control "power on" ;;
    pdu)  pdu on ;;
    atx)  kvmd POST "/api/atx/power?action=on&wait=1" >/dev/null ;;
  esac
}
machine_off() {
  case "$POWER_BACKEND" in
    none) no_power_control "power off" ;;
    pdu)  pdu off ;;
    atx)  kvmd POST "/api/atx/power?action=off_hard&wait=1" >/dev/null ;;
  esac
}
machine_cycle() {
  case "$POWER_BACKEND" in
    none) no_power_control "restart" ;;
    pdu)  PDU_CYCLE_SECONDS="${RESTART_OFF_SECONDS:-10}" pdu cycle ;;
    atx)  if [ "$(power_status)" = On ]; then kvmd POST "/api/atx/power?action=reset_hard&wait=1" >/dev/null
          else kvmd POST "/api/atx/power?action=on&wait=1" >/dev/null; fi ;;
  esac
}

# Generic key names (shared with the other providers) to kvmd's key codes.
kvmd_key() {
  local k="${1,,}"
  case "$k" in
    delete|del) echo Delete ;; kpdelete|kpdel) echo NumpadDecimal ;; enter|return) echo Enter ;;
    esc|escape) echo Escape ;; up) echo ArrowUp ;; down) echo ArrowDown ;; left) echo ArrowLeft ;;
    right) echo ArrowRight ;; tab) echo Tab ;; space) echo Space ;; backspace) echo Backspace ;;
    home) echo Home ;; end) echo End ;; pageup) echo PageUp ;; pagedown) echo PageDown ;; insert) echo Insert ;;
    ctrl|control) echo ControlLeft ;; alt) echo AltLeft ;; shift) echo ShiftLeft ;; meta|win|super) echo MetaLeft ;;
    f[1-9]|f1[0-2]) echo "F${k#f}" ;;
    [a-z]) echo "Key${k^^}" ;;
    [0-9]) echo "Digit$k" ;;
    *) log_error "unknown key '$1'"; return 1 ;;
  esac
}

# hid_sequence TOKEN...: Delete F11 Up Enter Ctrl+Alt+Delete Downx3 wait:1500
hid_sequence() {
  local tok key n i part keys
  for tok in "$@"; do
    case "$tok" in
      wait:*) sleep_ms "${tok#wait:}"; continue ;;
    esac
    n=1
    if [[ "$tok" =~ ^(.+)[xX]([0-9]+)$ ]] && ! kvmd_key "$tok" >/dev/null 2>&1; then
      tok="${BASH_REMATCH[1]}"; n="${BASH_REMATCH[2]}"
    fi
    for ((i = 0; i < n; i++)); do
      if [[ "$tok" == *+* ]]; then
        keys=""
        for part in ${tok//+/ }; do key=$(kvmd_key "$part") || return 1; keys="${keys:+$keys,}$key"; done
        kvmd POST "/api/hid/events/send_shortcut?keys=$keys" >/dev/null || return 1
      else
        key=$(kvmd_key "$tok") || return 1
        kvmd POST "/api/hid/events/send_key?key=$key" >/dev/null || return 1
      fi
      sleep_ms "${KVMD_KEY_GAP_MS:-100}"
    done
  done
}

# Screen check for the boot macro (BOOT_MACRO_MENU_CHECK=text:<regex> and friends): kvmd takes
# a snapshot and runs its own OCR on it. Needs the streamer and tesseract on the KVM (both are
# part of PiKVM OS). Brightness checks (bright: / dark:) are not available here.
screen_text() {
  kvmd GET "/api/streamer/snapshot?ocr=true&ocr_langs=${KVMD_OCR_LANGS:-eng}" \
    || { log_error "could not read the screen through kvmd (no video signal, or no OCR on this KVM?)"; return 1; }
}
