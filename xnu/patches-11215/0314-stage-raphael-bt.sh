#!/usr/bin/env bash
# Stage the raphael WCN3990 Bluetooth driver (patch 0314 registers it).
#
# The sources come from the iOS 16.5 hackios-raphael tree
# (bsd/dev/hakios.raphael-bt.c and its platform/power/RPMh headers), adapted
# for xnu-11215: plain kernel printf logging, no loader log ring, a no-op
# runtime IOKit publish (the ADT carries /arm-io/bluetooth), and the RPMh
# BT rail helpers hooked into hakios.wifi.c.
#
# Nothing runs unless the boot argument raphael_bt=N (or btr=N) is given.
set -euo pipefail
here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
test -f bsd/conf/files
test -d bsd/dev
test -d bsd/sys
install -m 0644 \
	"$here/hakios.raphael-bt.c" \
	"$here/hakios.raphael-bt-platform.h" \
	"$here/hakios.raphael-bt-power.h" \
	"$here/hakios.raphael-bt-rpmh.h" \
	"$here/hakios.raphael-rpmh.h" \
	bsd/dev/
install -m 0644 "$here/hakios.raphael-bt.h" bsd/sys/hakios.raphael-bt.h
