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
  ff_tls "$KVMD_BASE" || return 1
  out=$(printf 'header = "X-KVMD-User: %s"\nheader = "X-KVMD-Passwd: %s"\n' "${u//\"/\\\"}" "${p//\"/\\\"}" |
    ff_curl -K - -sS --fail-with-body --max-time "${KVMD_TIMEOUT:-20}" -X "$method" -w '\n%{http_code}' "$@" "$KVMD_BASE$path")
  rc=$?
  http=${out##*$'\n'}
  [ "$out" = "$http" ] || printf '%s\n' "${out%$'\n'*}"
  case "$http" in 401|403) log_error "kvmd on $BMC_ENDPOINT rejected the credentials (HTTP $http)"; return "$FF_AUTH_EXIT" ;; esac
  return "$rc"
}
# Asked by the shared library before it switches a PDU outlet with the instance's own key:
# does kvmd accept the caller's login?
caller_check() { kvmd GET /api/auth/check >/dev/null; }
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

# Key names and the token grammar come from the shared library (ff_key_steps: one table for all
# providers), which gives USB HID codes. kvmd wants its own key names, so this maps code to name.
kvmd_key() {
  local c=$1
  case "$c" in
    40) echo Enter ;; 41) echo Escape ;; 42) echo Backspace ;; 43) echo Tab ;; 44) echo Space ;;
    73) echo Insert ;; 74) echo Home ;; 75) echo PageUp ;; 76) echo Delete ;; 77) echo End ;; 78) echo PageDown ;;
    79) echo ArrowRight ;; 80) echo ArrowLeft ;; 81) echo ArrowDown ;; 82) echo ArrowUp ;;
    88) echo NumpadEnter ;; 99) echo NumpadDecimal ;; 39) echo Digit0 ;;
    *) if   [ "$c" -ge 4 ]  && [ "$c" -le 29 ]; then printf 'Key%b\n' "\\$(printf '%03o' $((c + 61)))"
       elif [ "$c" -ge 30 ] && [ "$c" -le 38 ]; then echo "Digit$((c - 29))"
       elif [ "$c" -ge 58 ] && [ "$c" -le 69 ]; then echo "F$((c - 57))"
       else log_error "kvmd has no key name for HID code $c"; return 1; fi ;;
  esac
}
kvmd_modifiers() { # modifier byte -> "ControlLeft,AltLeft," (with the trailing comma)
  local m=$1 i out="" names=(ControlLeft ShiftLeft AltLeft MetaLeft ControlRight ShiftRight AltRight MetaRight)
  for i in 0 1 2 3 4 5 6 7; do (( m & (1 << i) )) && out+="${names[i]},"; done
  printf '%s' "$out"
}

# hid_sequence TOKEN...: Delete F11 Up Enter Ctrl+Alt+Delete Downx3 wait:1500
hid_sequence() {
  local steps kind x y key
  steps=$(ff_key_steps "$@") || return 1
  # Every key must have a kvmd name before the first one is sent.
  while read -r kind x y; do [ "$kind" != key ] || kvmd_key "$y" >/dev/null || return 1; done <<<"$steps"
  while read -r kind x y; do
    case "$kind" in
      wait) sleep_ms "$x"; continue ;;
      key)  key=$(kvmd_key "$y") || return 1
            if [ "$x" = 0 ]; then kvmd POST "/api/hid/events/send_key?key=$key" >/dev/null || return $?
            else kvmd POST "/api/hid/events/send_shortcut?keys=$(kvmd_modifiers "$x")$key" >/dev/null || return $?; fi
            sleep_ms "${KVMD_KEY_GAP_MS:-100}" ;;
    esac
  done <<<"$steps"
}

# Screen check for the boot macro (BOOT_MACRO_MENU_CHECK=text:<regex> and friends): kvmd takes
# a snapshot and runs its own OCR on it. Needs the streamer and tesseract on the KVM (both are
# part of PiKVM OS). Brightness checks (bright: / dark:) are not available here.
screen_text() {
  kvmd GET "/api/streamer/snapshot?ocr=true&ocr_langs=${KVMD_OCR_LANGS:-eng}" \
    || { log_error "could not read the screen through kvmd (no video signal, or no OCR on this KVM?)"; return 1; }
}
