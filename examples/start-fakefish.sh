#!/bin/bash
# Start one FakeFish container per KVM. Settings come from ../.env; per-machine overrides
# from examples/<name>.env if that file exists (e.g. PDU_OUTLET, BOOT_MACRO).
set -euo pipefail
here=$(cd "$(dirname "$0")/.." && pwd)
set -a; . "$here/.env"; set +a
locks="${XDG_RUNTIME_DIR:-/tmp}/fakefish-locks"; mkdir -p "$locks"
for inst in $INSTANCES; do
  case "$inst" in *=*) IFS== read -r name ip port <<<"$inst" ;; *) IFS=: read -r name ip port <<<"$inst" ;; esac
  args=(-d --rm --name "fakefish-$name" --network host -v "$locks:/run/fakefish-locks:z" -e FAKEFISH_LOCK_DIR=/run/fakefish-locks)
  for v in POWER_BACKEND STATUS_PROBE BOOT_ONCE_STRATEGY BOOT_MACRO UNIFI_URL UNIFI_API_KEY UNIFI_SITE PDU; do
    [ -n "${!v:-}" ] && args+=(-e "$v")
  done
  [ -f "$here/examples/$name.env" ] && args+=(--env-file "$here/examples/$name.env")
  podman run "${args[@]}" "$IMAGE" --remote-bmc "$ip" --listen-port "$port" --tls-mode=adhoc
done
