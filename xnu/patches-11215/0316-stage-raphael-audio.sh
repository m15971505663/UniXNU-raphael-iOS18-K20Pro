#!/usr/bin/env bash
# Stage the raphael audio path from hackios-raphael (iOS 16.5) for xnu-11215:
#   hakios.adsp.c    audio DSP (LPASS) bring-up, GLINK/QRTR/APR
#   hakios.sound.c   AFE/ADM/ASM playback path + TFA9874 amplifier + media sink
#   hakios.guard.c   speaker protection (software guard)
#   hakios.audio.c   /dev/hakios-audio (iOS audio HAL plug-in -> kernel)
#   hakios.speaker.c Awinic amplifier path (linked for sound.c; not used on raphael)
#   hakios.raphael-tfa*.h  raphael TFA9874 transport/settings
#   hakios.audio.h   shared kernel/userland ABI installed as bsd/sys/hakios.audio.h
#
# Patch 0316 registers the sources in bsd/conf/files and calls hakios_audio_init() /
# hakios_adsp_init() from bsd_init. Nothing runs unless boot-args ask for it:
#   adsp=1   start the audio DSP and keep it + the APR link up
#   sound=1..4  raphael sound probes (1 port, 2 stream, 3 tone+amp, 4 iOS media)
#
# Firmware (adsp.mdt + adsp.b00..b13) is read from the root filesystem through
# hakios_image_file() -> /usr/local/share/firmware/wifi/ (private, never in git).
set -euo pipefail
here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
test -f bsd/conf/files
test -d bsd/dev
test -d bsd/sys
install -m 0644 \
	"$here/hakios.adsp.c" \
	"$here/hakios.sound.c" \
	"$here/hakios.audio.c" \
	"$here/hakios.guard.c" \
	"$here/hakios.speaker.c" \
	"$here/hakios.raphael-tfa.h" \
	"$here/hakios.raphael-tfa-settings.h" \
	bsd/dev/
install -m 0644 "$here/hakios.audio.h" bsd/sys/hakios.audio.h
