#!/bin/bash
# Play the boot macro now. For machines without power control: power the machine on by hand,
# then run this (podman exec <container> env BMC_ENDPOINT=... BMC_USERNAME=... BMC_PASSWORD=...
# /opt/fakefish/custom_scripts/play-boot-macro.sh).
. "$(dirname "$0")/common.sh"
run_boot_macro
