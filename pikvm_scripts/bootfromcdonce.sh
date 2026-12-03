#!/bin/bash
# "Boot once from CD". kvmd cannot set a one-time boot override, so this follows
# BOOT_ONCE_STRATEGY (see the shared library): passive (default) or macro.
# With POWER_BACKEND=none nothing here can power the machine on, so a macro can only be played
# by hand at the right moment:  BOOT_MACRO=<name> ./play-boot-macro.sh
. "$(dirname "$0")/common.sh"
bootonce_request
