#!/bin/bash
# Exercises every script against tests/fake-kvmd.py. No KVM and no container needed:
#   tests/run.sh            (uses ../fakefish-ipmi/lib unless FAKEFISH_LIB is set)
set -u
here=$(cd "$(dirname "$0")/.." && pwd)
work=$(mktemp -d); port=$((20000 + RANDOM % 20000))
export FAKEFISH_LIB="${FAKEFISH_LIB:-$here/../fakefish-ipmi/lib/fakefish-lib.sh}" FAKEFISH_STATE_DIR="$work/state"
export BMC_ENDPOINT="http://127.0.0.1:$port" BMC_USERNAME=admin BMC_PASSWORD='s3cret"x' KVMD_KEY_GAP_MS=0
python3 "$here/tests/fake-kvmd.py" "$port" "$work/calls.log" & srv=$!
trap 'kill $srv 2>/dev/null; rm -r "$work"' EXIT
for i in 1 2 3 4 5 6 7 8 9 10; do curl -s -o /dev/null "http://127.0.0.1:$port/x" && break; sleep 0.2; done
s="$here/pikvm_scripts"; fails=0
check() { # description, expected exit code (or "fail" for any non-zero), command...
  local what=$1 want=$2; shift 2
  "$@" >"$work/out" 2>"$work/err"; local rc=$?
  if [ "$rc" = "$want" ] || { [ "$want" = fail ] && [ "$rc" != 0 ]; }; then echo "ok    $what"; else echo "FAIL  $what (exit $rc, wanted $want)"; sed 's/^/        /' "$work/err"; fails=$((fails + 1)); fi
}
out_is() { [ "$(cat "$work/out")" = "$1" ] || { echo "FAIL  expected output '$1', got '$(cat "$work/out")'"; fails=$((fails + 1)); }; }
called() { grep -q "$1" "$work/calls.log" || { echo "FAIL  expected a call matching: $1"; fails=$((fails + 1)); }; }
iso="http://127.0.0.1:$port/iso/agent.x86_64.iso?token=abc"

check "none: status needs STATUS_PROBE"       1 "$s/status.sh"
check "none: status from a fixed probe"       0 env STATUS_PROBE=fixed:On "$s/status.sh"; out_is On
check "none: power off is refused"            1 env STATUS_PROBE=fixed:On "$s/poweroff.sh"
check "none: restart is refused"              1 env STATUS_PROBE=fixed:On "$s/restart.sh"
check "none: graceful shutdown is refused"    1 "$s/gracefulshutdown.sh"
check "atx: status reads the power LED"       0 env POWER_BACKEND=atx "$s/status.sh"; out_is Off
check "atx: power on"                         0 env POWER_BACKEND=atx "$s/poweron.sh"; called '/api/atx/power {"action": "on"'
check "atx: restart while on is a hard reset" 0 env POWER_BACKEND=atx "$s/restart.sh"; called '"action": "reset_hard"'
check "atx: power off is a hard off"          0 env POWER_BACKEND=atx "$s/poweroff.sh"; called '"action": "off_hard"'
check "wrong password exits 3"                3 env POWER_BACKEND=atx BMC_PASSWORD=nope "$s/status.sh"
check "mount downloads and connects"          0 "$s/mountcd.sh" "$iso"
called '/api/msd/write_remote {"image": "agent.x86_64.iso"'; called '/api/msd/set_params {"cdrom": "1", "image": "agent.x86_64.iso"}'
before=$(wc -l <"$work/calls.log")
check "mounting the same image again is a no-op" 0 "$s/mountcd.sh" "$iso"
[ $(( $(wc -l <"$work/calls.log") - before )) = 1 ] || { echo "FAIL  second mount made more than the one state read"; fails=$((fails + 1)); }
check "mount rejects a non-http URL"          1 "$s/mountcd.sh" "file:///etc/passwd"
check "media status prints the connected image" 0 "$s/mediastatus.sh"; out_is agent.x86_64.iso
check "wrong password exits 3: mount"         3 env BMC_PASSWORD=nope "$s/mountcd.sh" "$iso"
check "wrong password exits 3: media status"  3 env BMC_PASSWORD=nope "$s/mediastatus.sh"
check "unmount disconnects"                   0 "$s/unmountcd.sh"; called '/api/msd/set_connected {"connected": "0"}'
check "unmount with nothing connected"        0 "$s/unmountcd.sh"
check "media status prints nothing when disconnected" 0 "$s/mediastatus.sh"; out_is ""
check "boot once, passive"                    0 "$s/bootfromcdonce.sh"
check "boot once, macro: arms"                0 env BOOT_ONCE_STRATEGY=macro BOOT_MACRO=f11-first-entry "$s/bootfromcdonce.sh"
[ -f "$work/state/bootonce-armed" ] || { echo "FAIL  macro was not armed"; fails=$((fails + 1)); }
check "boot once, macro: unknown name fails"  1 env BOOT_ONCE_STRATEGY=macro BOOT_MACRO=nope "$s/bootfromcdonce.sh"
check "armed macro plays on the next power-on" 0 env POWER_BACKEND=atx BOOT_MACRO=f11-first-entry BOOT_MACRO_START_DELAY_MS=0 BOOT_MACRO_ENTER_COUNT=2 BOOT_MACRO_ENTER_INTERVAL_MS=0 BOOT_MACRO_MENU_DELAY_MS=0 BOOT_MACRO_CONFIRM_DELAY_MS=0 BOOT_MACRO_CONFIRM_INTERVAL_MS=0 "$s/poweron.sh"
called '/api/hid/events/send_key {"key": "F11"}'; called '/api/hid/events/send_key {"key": "Enter"}'
[ ! -f "$work/state/bootonce-armed" ] || { echo "FAIL  macro stayed armed"; fails=$((fails + 1)); }
m="BOOT_MACRO=f11-first-entry BOOT_MACRO_START_DELAY_MS=0 BOOT_MACRO_ENTER_COUNT=1 BOOT_MACRO_ENTER_INTERVAL_MS=0 BOOT_MACRO_MENU_DELAY_MS=0 BOOT_MACRO_CONFIRM_DELAY_MS=0 BOOT_MACRO_CONFIRM_INTERVAL_MS=0 SCREEN_CHECK_INTERVAL_MS=50"
check "screen text needs a video signal"       1 bash -c ". '$s/common.sh'; screen_text"
echo "Red Hat Enterprise Linux 9.6 login:" > "$work/screen.txt"; : > "$work/calls.log"
check "menu check fails on another screen"     1 env $m BOOT_MACRO_MENU_CHECK='text:boot (menu|override)' BOOT_MACRO_MENU_TIMEOUT_MS=200 bash -c ". '$s/common.sh'; run_boot_macro"
called '{"key": "F11"}'; grep -q '"Enter"' "$work/calls.log" && { echo "FAIL  navigation keys were sent without the menu"; fails=$((fails + 1)); }
echo "Please select boot device: Boot Menu" > "$work/screen.txt"
check "menu check passes on the boot menu"     0 env $m BOOT_MACRO_MENU_CHECK='text:boot (menu|override)' bash -c ". '$s/common.sh'; run_boot_macro"
called '{"key": "Enter"}'
check "result check fails without the text"    1 env $m BOOT_MACRO_RESULT_CHECK=text:CoreOS BOOT_MACRO_RESULT_TIMEOUT_MS=200 bash -c ". '$s/common.sh'; run_boot_macro"
check "a brightness check is refused here"     1 env $m BOOT_MACRO_MENU_CHECK=bright:60 bash -c ". '$s/common.sh'; run_boot_macro"
check "key chords and repeats"                0 bash -c ". '$s/common.sh'; hid_sequence Ctrl+Alt+Delete Downx2 wait:1 a"
called '/api/hid/events/send_shortcut {"keys": "ControlLeft,AltLeft,Delete"}'; called '{"key": "KeyA"}'
[ "$(grep -c '"key": "ArrowDown"' "$work/calls.log")" = 2 ] || { echo "FAIL  Downx2 did not send two presses"; fails=$((fails + 1)); }
check "keys: keypad, raw code and right-hand modifier" 0 bash -c ". '$s/common.sh'; hid_sequence KpEnter 0x63 RShift+F12"
called '{"key": "NumpadEnter"}'; called '{"key": "NumpadDecimal"}'; called '{"keys": "ShiftRight,F12"}'
: > "$work/calls.log"
check "keys: a code kvmd cannot name sends nothing" 1 bash -c ". '$s/common.sh'; hid_sequence Enter 0xE8"
grep -q hid/events "$work/calls.log" && { echo "FAIL  keys were sent before the unknown one was noticed"; fails=$((fails + 1)); }
# PDU backend: the outlet is switched with the instance's key, so kvmd has to accept the caller first.
mkdir -p "$work/bin" "$work/locks"
cat > "$work/bin/unifi-pdu" <<'EOF3'
#!/bin/bash
echo "pdu $*" >> "$FAKE_LOG"; [ "$1" = status ] && echo Off; exit 0
EOF3
chmod +x "$work/bin/unifi-pdu"
pdu="env FAKE_LOG=$work/calls.log POWER_BACKEND=pdu UNIFI_PDU_BIN=$work/bin/unifi-pdu FAKEFISH_LOCK_DIR=$work/locks"
check "pdu: reading the outlet needs no login"     0 $pdu BMC_PASSWORD=wrong "$s/status.sh"
check "pdu: a wrong login switches nothing"        3 $pdu BMC_PASSWORD=wrong "$s/poweron.sh"
check "pdu: restart with a wrong login"            3 $pdu BMC_PASSWORD=wrong "$s/restart.sh"
grep -q "pdu on\|pdu cycle" "$work/calls.log" && { echo "FAIL  the outlet was switched for a caller kvmd rejected"; fails=$((fails + 1)); }
check "pdu: the right login switches the outlet"   fail $pdu POWER_WAIT_SECONDS=0 "$s/poweron.sh"; called 'pdu on'
echo; [ "$fails" = 0 ] && echo "all passed" || { echo "$fails failed"; exit 1; }
