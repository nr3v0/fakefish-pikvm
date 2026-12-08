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
  its instance env file, `~/.config/fakefish/fakefish-<name>.env` (`STATUS_PROBE=ping:<machine address>`).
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
| `quadlet.mk`, `quadlet/` | `make run` (throw-away containers) and the Quadlet units; the same file in every provider |
| `VERSION`, `CHANGELOG.md` | The release number and what changed |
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

## Shared with the other providers

Everything the providers have in common is described once, in [the shared core's page](https://github.com/nr3v0/fakefish-ipmi/blob/main/docs/core.md):
[settings](https://github.com/nr3v0/fakefish-ipmi/blob/main/docs/core.md#settings), [who may do what](https://github.com/nr3v0/fakefish-ipmi/blob/main/docs/core.md#who-may-do-what), the [UniFi PDU outlet](https://github.com/nr3v0/fakefish-ipmi/blob/main/docs/core.md#unifi-pdu-outlet-power_backendpdu),
[boot once from CD](https://github.com/nr3v0/fakefish-ipmi/blob/main/docs/core.md#boot-once-from-cd) with key tokens and screen checks, [media state](https://github.com/nr3v0/fakefish-ipmi/blob/main/docs/core.md#media-state),
[running it](https://github.com/nr3v0/fakefish-ipmi/blob/main/docs/core.md#running-it) (`make run`, Quadlet units) and [versions and releases](https://github.com/nr3v0/fakefish-ipmi/blob/main/docs/core.md#versions-and-releases).

What is particular to this provider:

- **Power:** `POWER_BACKEND` is `none` (default), `pdu` or `atx`.
- **Caller check** (before a PDU switch): `GET /api/auth/check` on kvmd with the caller's login.
- **Login failures:** kvmd answers 401 or 403 for a bad login; both become exit 3.
- **Key names:** kvmd has its own; the provider maps the shared table to them. A raw `0xNN` code that kvmd has no
  name for is refused before anything is sent.
- **Screen checks:** only `text:`. kvmd takes the snapshot and runs its own OCR (`/api/streamer/snapshot?ocr=true`;
  `KVMD_OCR_LANGS`, default `eng`). Example: `BOOT_MACRO_MENU_CHECK='text:boot (menu|override)'`. Not run against a
  real KVM.
