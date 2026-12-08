# fakefish-pikvm

FakeFish (Redfish shim) in front of a PiKVM or BliKVM. Both run kvmd, so one provider covers both.
Builds on the shared core from `../fakefish-ipmi` (`make core`).

State on 2026-12-03: written from the kvmd documentation and an existing kvmd client.
It passes `make test`, which runs every script against a small fake kvmd. **It has never been run against a
real PiKVM or BliKVM**; the mass-storage (MSD) and HID calls in particular need checking on a unit.

## How these KVMs are used here

These KVMs are not tied to a machine: they get moved to whatever needs a console.
None has power wiring. So:

- Name an instance after the **KVM**, not the machine, and put today's attachment in
  `examples/<name>.env` (`STATUS_PROBE=ping:<machine address>`).
- `POWER_BACKEND=none` is the default. `Reset` returns an error that says so, and `PowerState` is a guess
  from `STATUS_PROBE`. **Do not use such an instance for fencing.**
- Virtual media works regardless: `InsertMedia`, then power the machine on by hand.
- If the machine sits on a UniFi PDU outlet, `POWER_BACKEND=pdu` with `PDU` and `PDU_OUTLET` gives real
  power control and state. `POWER_BACKEND=atx` is there for the day a unit gets wired to a power header.

## Layout

| Path | What |
|---|---|
| `pikvm_scripts/` | The eight contract scripts, `mediastatus.sh`, `common.sh`, and `play-boot-macro.sh` |
| `tests/` | `fake-kvmd.py` and `run.sh` (`make test`) |
| `examples/` | Start/stop scripts for throw-away containers |
| `quadlet/`, `quadlet.mk` | Quadlet template and the `render` / `install` targets |
| `.github/workflows/` | Build and push on a version tag |

## Behaviour worth knowing

- Credentials are the kvmd user and password from the Redfish caller. They reach `curl` on stdin, not on
  the command line.
- `mountcd.sh` has kvmd download the ISO itself (`/api/msd/write_remote`), selects it as a CD-ROM and
  connects the drive. It reuses an image only if name and size match. Older kvmd releases limit CD-ROM
  images to about 2.2 GB; set `MSD_CDROM=0` to present a flash drive instead.
- `bootfromcdonce.sh` follows `BOOT_ONCE_STRATEGY` (below). With no power control nothing can time a
  macro to a power-on, so `play-boot-macro.sh` plays `BOOT_MACRO` on demand after you press the button.
- Key names are the shared ones (`Delete`, `F11`, `Up`, `Ctrl+Alt+Delete`, `Downx3`, `wait:<ms>`), mapped to
  kvmd key codes in `common.sh`.

Settings are listed in the tables below.

## PiKVM / BliKVM settings

| Input | Meaning |
|---|---|
| `--remote-bmc` | KVM address (HTTPS assumed; give `http://...` to override) |
| Basic Auth | kvmd user and password |
| `MSD_CDROM` | `1` (default) CD-ROM, `0` flash drive |
| `MSD_REMOVE_ON_EJECT` | `true` deletes the image on eject |
| `POWER_WAIT_SECONDS` | How long to wait for the state after a power action, default 30 |

## Settings shared by providers on the core

| Variable | Values | Meaning |
|---|---|---|
| `POWER_BACKEND` | `dc` (JetKVM default), `atx` (kvmd), `pdu`, `none` (PiKVM default) | How power is switched and read |
| `STATUS_PROBE` | `ping:<addr>`, `tcp:<addr>:<port>`, `fixed:On`, `fixed:Off` | With `POWER_BACKEND=none`: how `PowerState` is guessed. Unset means `GET Systems/1` returns 503. |
| `RESTART_OFF_SECONDS` | 5 (dc), 10 (pdu) | Off time during a restart |
| `BOOT_ONCE_STRATEGY` | `passive` (default), `macro` | See "Boot once from CD" |
| `BOOT_MACRO` | a name, default `default` | Which macro `macro` plays |
| `FAKEFISH_LOCK_DIR` | a directory | Where locks live. Mount one shared volume here in every container that uses the same PDU. |
| `IS_DEBUG` | `true` | Debug logging from the scripts |

### UniFi PDU outlet (`POWER_BACKEND=pdu`)

`unifi-pdu status|watts|on|off|cycle|list` (`/opt/fakefish/bin/unifi-pdu` in the images) is the single helper every
provider uses. It is a small Go program in the shared core.

| Variable | Meaning |
|---|---|
| `UNIFI_URL` | Controller, e.g. `https://unifi.example.lan` |
| `UNIFI_API_KEY` | A UniFi Network API key, supplied at run time (never built into the image). Or `UNIFI_API_KEY_FILE`, or a secret mounted at `/run/secrets/unifi_api_key` |
| `UNIFI_SITE` | Default `default` |
| `PDU` | The PDU's MAC, controller name or IP |
| `PDU_OUTLET` | Outlet index |
| `UNIFI_VERIFY_TLS` | `true` to verify the controller certificate |
| `UNIFI_DRY_RUN` | `1` prints what a switch would do and changes nothing |

A switch takes a lock per PDU, rewrites only its own outlet's entry, then waits until the PDU reports the
new relay state, re-applying up to three times if another writer undid it.

## Boot once from CD

Only IPMI can set a real one-time override. For KVMs, `bootfromcdonce.sh` follows `BOOT_ONCE_STRATEGY`:

- **`passive`**: does nothing. Put the USB CD ahead of the disk in the firmware boot order once, and
  mounting the ISO is what boots it. Also right for a blank disk.
- **`macro`**: *arms* a key macro. It is not played yet, because the caller sends its own `Reset` next.
  `poweron.sh` or `restart.sh` plays it right after the next real power-on, then disarms it.

A macro is chosen by name with `BOOT_MACRO` and looked up as `<name>.sh` or `<name>.env`, first in the
provider's `custom_scripts/macros/`, then in the shared `lib/macros/`:

- **`<name>.env`** sets variables for the built-in sequence. Any of them can also be set on the instance,
  which wins over the profile.

  | Variable | `default` profile | Step |
  |---|---|---|
  | `BOOT_MACRO_START_DELAY_MS` | 2000 | wait after power-on |
  | `BOOT_MACRO_ENTER_KEY`, `_ENTER_COUNT`, `_ENTER_INTERVAL_MS` | `KpDelete`, 6, 1500 | hammer the key that opens setup or the boot menu |
  | `BOOT_MACRO_MENU_DELAY_MS` | 5000 | wait for the menu to draw |
  | `BOOT_MACRO_NAV_KEYS`, `_NAV_INTERVAL_MS` | `Left Up Up`, 300 | move to the CD entry |
  | `BOOT_MACRO_CONFIRM_DELAY_MS`, `_CONFIRM_KEYS`, `_CONFIRM_INTERVAL_MS` | 1000, `Enter Enter`, 500 | confirm |

- **`<name>.sh`** is a script for anything else. It is sourced with `hid_sequence`, `sleep_ms`, `log_info`
  and `BOOT_MODE` available: `hid_sequence wait:1500 F12x8 wait:3000 Down Enter`.

Key tokens are the same on every provider: `Delete`, `KpDelete`, `Enter`, `Esc`, `Up`/`Down`/`Left`/`Right`,
`Tab`, `Space`, `F1`-`F12`, letters, digits, chords like `Ctrl+Alt+Delete`, repeats like `Downx3`, and
`wait:<ms>`. Shipped profiles: `default` (the sequence the multiaz mini PCs used), `f11-first-entry` and
`example-script` (templates, not tried on any machine).

### Screen checks

A macro on timing alone sends its navigation keys whether or not the menu appeared: into a login prompt, if the
machine booted its disk instead. With a check the macro looks at the screen between the two halves:

| Variable | Meaning |
|---|---|
| `BOOT_MACRO_MENU_CHECK` | Checked after the enter keys. The navigation keys are only sent once it passes; otherwise the macro fails and sends nothing more |
| `BOOT_MACRO_MENU_TIMEOUT_MS` | How long to wait for it, default 20000 |
| `BOOT_MACRO_RESULT_CHECK` | Checked after the confirm keys; the macro fails if it does not pass |
| `BOOT_MACRO_RESULT_TIMEOUT_MS` | How long to wait for it, default 60000 |

A check is `bright:<n>` (mean screen brightness, 0 to 255, at least n), `dark:<n>` (at most n) or `text:<regex>`
(the text on the screen matches, case ignored). A `.sh` macro can call `wait_for_screen <check> [timeout-ms]`
itself. Both are off unless set.

On a PiKVM or BliKVM only `text:` is available: kvmd takes the snapshot and runs its own OCR
(`/api/streamer/snapshot?ocr=true`; `KVMD_OCR_LANGS`, default `eng`). Example:
`BOOT_MACRO_MENU_CHECK='text:boot (menu|override)'`. Not run against a real KVM.

## Login failures and media state

- A script exits **3** when the device rejects the caller's user name or password, and FakeFish
  answers **401**. Any other failure exits 1 (400, or 503 for a status read).
- `mediastatus.sh` prints what the device has attached as the virtual CD, or nothing. FakeFish runs
  it for `GET VirtualMedia/Cd`, so the answer is right after a container restart and after a change
  made on the device itself. `FAKEFISH_MEDIA_STATE=memory` turns that off.
- kvmd answers 401 or 403 for a bad login; both become exit 3.

## Persistent service (Quadlet)

The same in every FakeFish provider repository (`quadlet.mk`, `quadlet/`):

```sh
cp .env.example .env      # INSTANCES="<name>=<KVM address>=<port> ..."
make render               # one unit per machine in out/, from quadlet/*.container.tpl (envsubst)
make diff                 # compare with the installed units
make install              # copy to ~/.config/containers/systemd/, restart the user services
make status
make uninstall
```

Each machine gets a rootless user unit `fakefish-<name>.service` that publishes its port, shares a lock folder
with the other instances on the host, and reads its settings from `~/.config/fakefish/fakefish-<name>.env`
(created from `quadlet/instance.env.example` on the first install; edit it, then restart the unit). An installed
unit that differs from the rendered one is not replaced unless you pass `FORCE=1`. With linger enabled
the units start at boot. For a registry image set `IMAGE=<registry>/<org>/fakefish-...` on the make command line
and uncomment `AutoUpdate=registry` in the template.

## Releases

`.github/workflows/release.yml` runs when a tag `vX.Y.Z` is pushed: tests, builds the image and pushes it with
that tag. By default it pushes to `ghcr.io/<owner>` with the workflow's own token and does not touch `latest`.
Repository variables change that: `REGISTRY`, `RUNNER` (a registry that is not reachable from the internet needs a
self-hosted runner), `PUSH_LATEST=true`, and the secrets `REGISTRY_USER` / `REGISTRY_PASSWORD`. The workflow has
not run yet.
