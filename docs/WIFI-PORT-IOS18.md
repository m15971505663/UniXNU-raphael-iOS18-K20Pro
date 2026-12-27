# Wi-Fi on iOS 18 (xnu-11215): bringing the Helium stack over

Status: **stage A done and validated on the phone** — the iOS 16 glue compiles, links and runs in xnu-11215; a `wifi=1` boot reaches the firmware step (run 43673761041, `kern.sweet_wifi_firmware_lookups = 1`). the ath10k object is built in CI and linked into the kernel (run 43675647584). Stage C (firmware + runtime) is next. See §Stage A log and §Stage B. The only working Wi-Fi stack for raphael is in the iOS 16.5 tree
(`repo`, xnu-8796.121.2, branch `ios16-raphael-cleanup` / `raphael-bringup`), verified there with 2.4 GHz
WPA2 and 5 GHz WPA3 SAE plus real traffic. The iOS 18 tree (`jacky-ios18`, xnu-11215.81.4) has no Wi-Fi at
all (bergamota's `beryllium_wlan.c` is a WCN3990/BT bring-up ladder, not a driver), so Wi-Fi on iOS 18 means
porting the iOS 16 stack.

## What the stack is made of (source: `repo`, all LGPL/BSD except the firmware)

| Piece | Where | Size |
| --- | --- | --- |
| Kernel glue (ICNSS/MPSS/PAS, SMEM, SMP2P, GLINK, QRTR, RMTFS, TFTP, WLAN firmware load) | `xnu/files/bsd/dev/hakios.wifi.c` | 5666 lines |
| Stand-in for the WLAN firmware's QMI service (wifi_lx=1 / step 15) | `hakios.wlfw.c`, `hakios.wlfw_ath11k.h` | 545 |
| QRTR/QMI transport over GLINK | `hakios.qmi.c` | 963 |
| LinuxKPI OS layer (`lx_os_*`: MMIO map, IRQs, threads, net attach, options) | `hakios.lx.c` | 586 |
| Kernel network interface (ifnet/mbuf KPI) | `hakios.net.c` | 428 |
| Station boundary for Apple80211 | `hakios.sta.c` | ~400 |
| Apple80211 user client | `hakios.apple80211.c` | ~700 |
| LinuxKPI + Linux ath10k + FreeBSD 15.1 linuxkpi + raphael shims, built into one object | `wifi/lx/**` (42 files) + `tools/mk-ath10k.py` | 368 KiB + one object |
| Headers | `xnu/files/bsd/sys/hakios.{input,qmi,qrtr,sta,lx,net}.h` | — |

The object exports exactly `lx_prepare`, `lx_start`, `lx_stop`, `lx_transmit` and imports `lx_os_*`,
`qmi_*`, `hakios_qmi_*` from the kernel glue (`mk-ath10k.py` refuses to link if any other symbol is
undefined).

## Boot flow (as in `repo`)

`bsd_init()` → `hakios_input_init()` → `hakios_wifi_init()`: with `wifi=1` it loads `fw-wifi/wpss.mdt`
into MPSS memory, brings up SMEM/SMP2P/GLINK/QRTR, does the ICNSS WLAN handshake (five PM8150L rails,
QDSS vote, MSA permissions), PAS-auths and starts the DSP, waits for the WLAN firmware READY, then hands
the radio to ath10k (`lx_start`), registers the net interface, and Apple80211 talks to it through
`hakios.sta.c`.

## Stage A — compile the kernel glue on xnu-11215 (first milestone)

1. Copy into `xnu/patches-11215/`: `hakios.wifi.c`, `hakios.wlfw.c`, `hakios.wlfw_ath11k.h`,
   `hakios.qmi.c`, `hakios.lx.c`, `hakios.net.c`, `hakios.sta.c`, `hakios.apple80211.c`, and the six
   `hakios.*.h` headers.
2. Stage script `0290-stage-hakios-wifi.sh` (same pattern as `0268`/`0274`): install the `.c`/`.h` into
   `bsd/dev/` and `bsd/sys/`.
3. Patch `0291`: add the eight `bsd/dev/hakios.*.c` lines to `bsd/conf/files` and call `hakios_wifi_init()`
   from `bsd_init()` next to `devfs_kernel_mount()` (repo's hook is in `bsd/kern/bsd_init.c`).
4. Until the ath10k object is linked, add `hakios.lx_stub.c` with the four exported entry points
   (`lx_prepare`/`lx_start`/`lx_stop`/`lx_transmit` returning `ENXIO`), so Stage A links.
5. `.github/workflows/xnu.yml`: the loop copies only `*.patch`/`*.sh` plus `sweet_scanout.*` and
   `raphael_dsi.*`; extend the `cp` lines with `hakios.*` so the stage script finds its sources.
6. Build and fix the API deltas. Expected ones (xnu-8796 → 11215):
   - `hakios.net.c`: `ifnet_allocate_extended`, `ifnet_attach`, `ifnet_input`, `mbuf_*` KPI (Skywalk-era
     signature changes), `ifnet_set_flags`, `kern_event` posting.
   - `kernel_thread_start` / `thread_deallocate`, `kalloc_data`/`zalloc_flags_t`, `ml_io_map` return types,
     `PE_parse_boot_argn`, `lck_mtx_*`, `kern_return_t` vs `int` in a few helpers.
   - `hakios.apple80211.c` `proc_selfname`, `kern_control` registration API.
7. Expect **many** errors on the first run; the CI collects them in `out/errors.txt` (the workflow's
   error-summary step already greps `fatal error:` lines).

## Stage B — build and link the ath10k object

`tools/mk-ath10k.py` must run on the macOS runner (it needs `xnu-deps/host/bin/ld64` and `nm`, and the
FreeBSD 15.1 + Linux 7.0.14 tarballs; cache them with actions/cache). Then link it:

- `dxb/build.sh` builds `link.filelist` and links with `-filelist`; add a hook after that line to append
  `$GITHUB_WORKSPACE/ath10k/out/ath10k.o` (or pass `WIFI_OBJECT`), with a check that the file exists so a
  silent omission fails the build.
- The stage-A stubs must then be dropped, or kept weak so the real object wins.

## Stage C — runtime bring-up on the phone

Same ladder as `repo/docs/RAPHAEL-WIFI.md`, but on 11215: `wifi=1` and `wifi_step=N` to stop at each stage,
`wifi_lx=2` for the driver, `wifi_bdf=bd_f11cn.bin`, `wifi_smmu=2`, `wifi_keep=1`, `wifi_wait=10`,
`wifi_listen=15`. Firmware (`wpss.mdt/b00..b31`, `wlanmdsp.mbn`, `firmware-5.bin`, `bd_f11cn.bin`) is
private and must stay out of the repo and out of CI; it goes into the boot image's `fw-wifi/`.

Known bug to fix on the way: in the iOS 16 tree, Wi-Fi off then on shows a network list but cannot
reconnect (`failed to power on device: -19`). The path to check is `wifi/lx/ath10k/host.c`:
`lx_start()` returns an error after a successful `ath10k_snoc_host_register()` without calling
`lx_stop()`, so the next start hits `platform_driver_register()`'s `if (driver || ...) return -ENODEV`.
A second suspect is the probe-failure path of `platform_driver_register()` (only `irq_detach()`, no
driver/drvdata reset). This fix belongs in `repo` (it is testable there) and should be carried over.

## Order of work

1. Stage A compile (this document's first milestone) — several CI rounds.
2. Stage B link — one or two rounds.
3. Stage C runtime: ICNSS/MPSS first, then QRTR/GLINK, then the driver, then scan/join; each stage is a
   boot with `wifi_step=N`.
4. `-19` off/on fix in `repo`, verified there, then carried over.

## Stage A log

Everything below is committed to `main`; the CI run is the `raphael kernel (xnu-11215, iOS 18)` workflow.

- `992d4d4` — the eight sources and six headers (as in `repo`), [`0290-stage-hakios-wifi.sh`](../xnu/patches-11215/0290-stage-hakios-wifi.sh)
  installs them, [`0291-hakios-wifi-files.patch`](../xnu/patches-11215/0291-hakios-wifi-files.patch) registers them in
  `bsd/conf/files` and calls `hakios_wifi_init()` after `devfs_kernel_mount()`. `hakios.wlfw_ath11k.h` is
  not carried: `hakios.wlfw.c` falls back to its "not built in" stubs when the header is absent.
- `hakios.wifi_shim.c` supplies the iOS 16 neighbours this tree does not have: `hakios_is_raphael()`
  (`sweet_board_raphael()` here), the SPMI arbiter lock, `hakios_image_file()`/`mdevgetkernelrange()`
  (firmware of the small image, empty for now), `HakiosWLANStart()` and the `gic_v3_spi_*` calls the
  LinuxKPI IRQ layer needs (they fail until `osfmk/arm64/gic_v3_irq.c` is ported in Stage C).
- First build (run 43632853827, 13m40s) reached compilation and stopped on four deltas, all fixed in
  `0ab0771`:
  - `kmem_alloc()`/`kmem_alloc_contig()` and `KMA_KOBJECT`/`KMA_ZERO`/`KMA_DATA` moved to
    `<vm/vm_kern_xnu.h>`; `hakios.wifi.c` and `hakios.lx.c` include it (`vm/vm_kern.h` no longer has them).
  - C17 does not allow a declaration after a label: the PD mapper's `respond:` needed a statement.
  - the shim's SPMI lock cannot be named `hakios_spmi_lock` (that is the function in the header); it is
    `hakios_spmi_arbiter_lock`.
  - `hakios.net.c`, `hakios.sta.c`, `hakios.apple80211.c`, `hakios.qmi.c` and `hakios.wlfw.c` compiled
    without a single error, which is better than expected for a 8796 → 11215 jump.
- Second build (run 43634170733) compiled every file of the glue and failed only at the link, on two
  symbols the iOS 16 port took from `xnuloader`: `loader_log_putc()` (the loader's log ring; every line
  already goes to `printf()`) and `loader_return()` (`wifi_return=1`). The shim answers both, the second
  by panicking with that explanation (`5054337`).
- Third build (run 43635362684) **succeeded**: `errors.txt` is empty, the kernel links and packages.
  Stage A is therefore done: the whole stack is inside the kernel, inert until `wifi=1`/`wifi_step=N`.
- `f32a117` counts the shim's firmware lookups (`kern.sweet_wifi_firmware_lookups`), because the
  stack's first lines print before the log link is up and so never reach the captured log. Run
  43673761041 built, and the phone booted it with `wifi=1`:
  - `kern.bootargs` carries `wifi=1` (iBoot passes it through), the kernel boots normally,
    `kern.sweet_fb` still reads `hz=59`, and `kern.sweet_wifi_firmware_lookups` is **1**.
  - That one lookup is the glue's own sequence: `hakios_wifi_init()` → `hakios_is_raphael()` true →
    `image_file("modem.mdt")` in `hakios.wifi.c` → the shim has no firmware to give → the "firmware is
    missing from the RAM image" return. So the whole stack is reached and inert, exactly as intended.
  - Wi-Fi itself still does nothing: the firmware (`wpss.mdt`, `wlanmdsp.mbn`, `firmware-5.bin`,
    `bd_f11cn.bin`) is not in an iOS 18 boot image yet. That, and the ath10k object, are Stage B/C.

## Stage B — the driver object

`44fcd2b` carries `wifi/lx` (49 files) and `tools/mk-ath10k.py` over from `repo`, with one change: the
object compiles against `xnu/patches-11215/hakios.lx.h` and `hakios.qmi.h` — the same files 0290 stages
into the kernel — so driver and kernel cannot disagree about the interface.

CI on the macOS runner:

- `xnu-deps/host/bin/ld64` and `nm` are wrappers around `xcrun -f ld` / `xcrun -f nm` (mk-ath10k.py
  expects those two names, as the iOS 16 tree's `xnu-deps/setup.sh` makes them there).
- `mk-ath10k.py` fetches Linux 7.0.14 and FreeBSD 15.1 (cached under `xnu-deps/build/ath10k`) and writes
  `xnu-deps/build/ath10k/out/ath10k.o`.
- [`0292-link-extra-objects.patch`](../xnu/patches-11215/0292-link-extra-objects.patch) teaches
  `makedefs/MakeInc.kernel` to append `KERNEL_EXTRA_OBJECTS` to the kernel's non-LTO file list, and to
  fail the link when a named object is missing. The Build step sets it to the ath10k object.
- `hakios.lx.c` keeps weak `lx_prepare`/`lx_start`/`lx_stop`/`lx_transmit`, so the real object takes over
  without removing the stubs (a build without the object still links).

Result: run 43675647584 built `ath10k.o` (975,243 bytes) and linked it — `errors.txt` empty, the run green.
Two things the first attempt needed: the SAE half wants `$THEOS/sdks/iPhoneOS16.5.sdk`, so the step aliases
Xcode's iPhoneOS SDK there (`4e6bd1b`); and the object's interface headers are the patch series' own
(`tools/mk-ath10k.py` names `xnu/patches-11215/hakios.lx.h`).

The kernel now contains the real driver: `lx_start()` resolves to ath10k.o's strong definition instead of
`hakios.lx.c`'s weak fallback. Nothing runs it yet — that needs the firmware (Stage C).

## Stage C — where the firmware comes from

The iOS 16 stack read `fw/` out of the small image xnuloader kept in memory. This boot chain has no such
image, so the files live on the root volume, where the GPU's already do:
`/usr/local/share/firmware/wifi/<name>`. `hakios_image_file()` in `hakios.wifi_shim.c` reads them from
there, keeps each name in a small cache (the glue asks for the same file once per segment and never frees
the result), and gives `0-rmtfs-ram` physically contiguous memory below 4 GiB — the RMTFS pool is not
firmware, `mpss_storage_prepare()` hands its physical range to the modem page by page.

Getting the files (this phone's own, never from anywhere else, never committed):

1. Reboot into recovery (`sweetreboot recovery`), which has a root shell.
2. `mount -t vfat -o ro /dev/block/by-name/modem /mnt/m` — the modem partition is FAT16 and holds
   `image/`: `modem.mdt`, `modem.b00..b31`, `wlanmdsp.mbn`, `bd_f11cn.bin`.
3. Pull those, plus the four NV partitions (`dd if=/dev/block/by-name/{modemst1,modemst2,fsg,fsc}`).
4. Generate the two files that are not firmware, exactly as `repo/README.md` does: `firmware-5.bin`
   (ath10k's metadata) and `0-rmtfs-ram` (0x310000 zero bytes).
5. [`tools/raphael/push-wifi-fw.sh`](../tools/raphael/push-wifi-fw.sh) copies the directory to
   `/usr/local/share/firmware/wifi/` on the phone (tar over ssh: the phone's sshd has no sftp).

Boot arguments for the run: `wifi=1 wifi_bdf=bd_f11cn.bin`, plus the staging knobs
(`wifi_step=N`, `wifi_smmu=2`, `wifi_keep=1`, `wifi_wait=10`, `wifi_listen=15`) as needed.

### Stage C — first runs

- The root-volume reader works: with the files in place a `wifi=1` boot reads them (`kern.sweet_wifi_firmware_lookups`
  goes from 1 to 33), and the system still boots and runs.
- The start itself does not get far: `kern.sweet_wifi_step` reads **110** — step 10 (`step_our_item`, the
  SMP2P item in the private SMEM partition the DSP shares) did not get through. Steps 6 (firmware), 7, 8
  and 9 did.
- Nothing of that was in the log, because a `wifi=1` start runs during `bsd_init`, before the log link is
  up, and the first `tell()` only comes at step 15. Two knobs now make it visible: the start prints each
  step as it begins and reports it in `kern.sweet_wifi_step` (1 while the radio's memory is taken,
  6..15 that step, 100+N if step N failed, 255 when it got through), and `wifi_delay=S` holds the start
  back S seconds so its lines reach the log.

#### What the log then showed (with `wifi_delay`)

The delay works: a `wifi=1 wifi_loud=1 wifi_delay=90` boot streams every line. The start gets through
step 6 (all 31 `modem.bNN` segments read from the root volume, 77,492,785 bytes written and read back
identical), step 7 (the APCS mailbox is already open: magic `MAIL`, version 1), step 8 (TrustZone accepts
the DSP header and the image's place) and step 9 (the image is in the DSP's memory, 0 words differ).

Step 10 creates the SMP2P item (428) and the two GLINK items (478, 479) in the private SMEM partition
(`0x860e3000`, 0x7c000 bytes) and then prepares the RMTFS pool. Its four NV snapshots are read and are the
expected sizes (8 MiB × 3, 256 KiB). The pool was the problem: `kmem_alloc_contig()` with `KMA_LOMEM`
alone placed it at physical `0x155858000` (5.7 GiB), and `mpss_storage_prepare()` refuses anything above
`UINT32_MAX - RMTFS_BYTES`. `max_pnum` — the page-number ceiling that check is about — is now passed
explicitly, which is what keeps it below 4 GiB.

## Stage C — 2026-12-26 results on raphael

The phone's own `/usr/local/share/firmware/wifi/` (from the modem/FSG/NV backups, with
`firmware-5.bin` and `0-rmtfs-ram` generated as above) was pushed on 2026-12-26.  Kernel run
`51874452136` (commit `90f476c`, including patch 0311) was booted with:

- `wifi=1 wifi_bdf=bd_f11cn.bin wifi_loud=1 wifi_delay=90` — all steps 6–15 passed,
  `kern.sweet_wifi_step=255`, `kern.sweet_wifi_firmware_lookups=42`, radio up 102.6 s after the
  kernel began (90 s of that was the log delay), `lx_start` returned 0 and the DSP stayed on.
- `wifi_scan=1` (with `wifi_delay=45`): 41 channels scanned in 3215 ms, 11 APs heard (8 at 2.4 GHz,
  3 at 5 GHz; strongest -51 dBm, weakest -84 dBm; 0 open, 5 without a name).  Scan details with
  SSIDs/BSSIDs stay only in the local debug log, not in this repository.
- `wifi=1 wifi_bdf=bd_f11cn.bin` alone (the current persistent `boot` image): SSH back ~27 s after
  boot, radio up 13.3 s after the kernel began, `kern.sweet_wifi_step=255`,
  `kern.sweet_wifi_firmware_lookups=42`, `en0` active.  Settings' main page now shows the Wi-Fi row
  enabled (not greyed), and the log has `HAKIOS IO80211: IO80211Interface/AppleWiFi/AppleWLANDriver/
  IO80211SkywalkInterface published`.

Not yet verified: joining a real network/DHCP/DNS/browsing (needs a test credential in
`/usr/local/share/firmware/wifi/network` or UI input), the contents/toggle of the Wi-Fi pane
(`prefs:root=WIFI` style deep links did not navigate; hardware touch is still unverified), and
reconnect/throughput/coexistence tests.

Patch 0311 also fixed `kern.sweet_reboot_mode=bootloader` on raphael (PM8150 PON read/write range +
PS_HOLD_RESET warm/hard reset config in `sweet_reboot.c`); `sweetreboot fastboot` from iOS now lands
in fastboot in 6–7 s, so subsequent test images can be iterated with `fastboot boot` without key
combinations.  Raw evidence for this run is under `调试记录/2026-12-26-wifi/` (outside the repo).

### Real network test (later on 2026-12-26)

With the phone's network file (`/usr/local/share/firmware/wifi/network`, private) and a real 2.4 GHz
WPA2-PSK AP:

- `wifi=1 wifi_bdf=bd_f11cn.bin wifi_sae=0 geoblock=0` joins successfully (auth, association,
  4-way handshake in ~37 ms, `THE NETWORK IS JOINED`, ~12–16 s after radio up).  The default
  `wifi_sae=1` cannot join this WPA2-only AP: the driver asks for SAE AKM and the AP's RSNE does
  not offer it (join result 45).
- After a default route via the Wi-Fi gateway and DNS, `getent` resolves and a CFNetwork HTTP GET
  to `http://www.baidu.com/` returns 200 (the same networking stack apps use).
- configd still does not run DHCP on en0.  Tried: no explicit Wi-Fi service; an explicit
  Ethernet-type service; an explicit IEEE80211/AirPort service; and patch 0312 (leave en0 without
  `HiddenConfiguration` when no `NetworkConfigurationOverrides` template is supplied).  configd
  either ignores en0 or removes its service.  The final image keeps 0311 and uses a rootfs helper
  `/usr/local/libexec/sweet-wifinet.sh`, started in the background by `sweet-earlyfix.sh`, which
  leaves a real IPv4 address alone when configd provides one, otherwise configures
  `192.168.5.222/24`, default via `192.168.5.1`, `/etc/resolv.conf`, and re-asserts the Wi-Fi default
  route for four minutes while configd starts.
- 5 GHz AP (`-5G`, channel 48, about -79/-80 dBm) failed twice: once association/auth passed but
  key installation timed out (`-60`, after 3 s); once the association response was parsed as
  `status 0 / station 0 / 0 bytes of elements`.  The scan and authentication path work on 5 GHz
  (hardware supports 802.11ac), so this is left as a driver/weak-signal issue; the phone is a 4G
  cellular device, which is unrelated to 5 GHz Wi-Fi.
- Final `boot` image: `boot-0311-wifi-final.img` (sha256 `4d0cc683…`), arguments `wifi=1
  wifi_bdf=bd_f11cn.bin wifi_sae=0 geoblock=0 wifi_mac=20:f4:78:0f:a5:e5`.  After persistent
  reboot: `step=255`, `lookups=43`, `geoblock=0`, en0 192.168.5.222/24, default via Wi-Fi gateway,
  CFNetwork 200; `sweetreboot fastboot` still lands in fastboot in 6 s and `fastboot reboot` brings
  the Wi-Fi network back.  The original `preferences.plist`/`NetworkInterfaces.plist` were restored
  (backup on the phone in `/private/var/tmp/sc-backup-20261226/`).

## 2026-12-26 follow-up: display seam fix updates the persistent boot image

The persistent boot image was later replaced by `boot-0311-swapsync1.img` (sha256
`e3cdd9cb74100c2c2b2f61d3559b769b261625880be689e10bbe3403ee4932d9`): same 0311 kernel (`17ce9a94…`),
same ADT and same Wi-Fi arguments as `boot-0311-wifi-final.img` (`4d0cc683…`), plus
**`sweetfb_swapsync=1`**.  That argument fixes the horizontal scrolling seam on iOS 18.
CoreAnimation ignores the +0x18 in-use hold, so `swapsync=0` (the 0271 default in scanout mode) lets
CA draw into the surface the panel is scanning; patch 0306 (`2a499ab`) made the honest latch wait
usable without freezing the UI.  After the persistent boot: `kern.sweet_fb` reports `swapsync=1`,
`swap_wait_timeouts=0`, `scanout_declines=0`, `copy_frames=1`; scrolling frame rate is roughly
23–53 fps during gestures; Wi-Fi still reports `step=255`, `lookups=43`, `geoblock=0`, with en0
192.168.5.222/24 via 192.168.5.1.  `sweetfb_tearwait=1` alone still showed partial frames
(`swapsync=0`); `sweetfb_gpucopy=1` (0310) was tried at run time (`gc_copies>0`,
`gc_drops=0`, `gc_busy=0`) but is not enabled (no proven speed-up or eye-confirmed seam test).
See
`调试记录/2026-12-26-display-seam/结论.md` and `刷机/20261226-display-seam/NOTES.md`.

Rootfs follow-up (same day): `/usr/local/libexec/sweet-earlyfix.sh` must also repair
`/private/var/containers/Shared/SystemGroup` (and `Shared/AppGroup`) directories left
`nobody(4294967294):000` by containermanagerd.  In particular when
`systemgroup.com.apple.lsd.iconscache/Library` and `Library/Caches` are mode 000,
`iconservicesagent` cannot write the icon cache and every home-screen icon shows a grey placeholder
grid after reboot (20 Shared/SystemGroup containers, 40 directories, were affected, also causing
EACCES retry noise from mobilegestaltcache/installcoordinationd/etc).  The live rootfs runs
earlyfix v4 (copy in `刷机/20261226-display-seam/sweet-earlyfix.sh`): repair those shared-group
paths first and the Data containers with `/var/jb/usr/bin/find` (`-uid 4294967294/65534`) instead
of forking `stat` per path; the old loop had burned about 1:06 CPU in earlyfix, v4 about 0.12 s.
Cold-boot tested: after deliberately restoring the iconscache dirs to `nobody:000`, the fresh boot
logged `fixed shared ...` and all home-screen icons loaded again.  A rootfs rebuild must merge
this earlyfix change (and the Wi-Fi static helper call) back into the rootfs postprocess template.

## 2026-12-26 optimization pass: stable join, DHCP, Settings Wi-Fi state and toggle

Four kernel fixes were needed after wifid was allowed to start from launchd (the earlier
`_LimitLoadToDeviceTree` filter on `com.apple.wifid` kept it out on raphael; the device-tree
limit was removed in the rootfs `launchd.plist` and `com.apple.wifid.plist` so Settings can
talk to `wifid`):

1. **Stale authentication response during association wait** (run `51902141183`, kernel
   `76cca4ac…`): a repeated authentication response could overwrite `radio->answer` while
   `station_join()` was waiting for the association response, so a successful status-0
   association was reported as `ASSOCIATION REFUSES (status 0), 0 bytes of elements` and
   `ECONNREFUSED (61)`. `management_received()` now accepts an authentication response only
   while `radio->reached < AUTH` and an association response only while
   `radio->reached == AUTH`.
2. **wifid power/join feedback loop** (run `51905828330`, kernel `51d8b0a9…`): `wifid`
   answers a power-changed event by setting POWER on; the station layer posted a fresh event
   even when already on and queued the standing join on every request. That made a tight
   loop that left and re-joined the network (`ESHUTDOWN 58` on the re-join) and burned CPU.
   `hakios_sta_ask_power()` is now a no-op for an unchanged state, the standing join is not
   re-queued when already joined, and `station_join()` is idempotent for the same network.
3. **iOS 18 scan request size and soft power switch** (run `51909776095`, kernel `defa3dd4…`):
   - `wifid` sends a 5528-byte scan request while the iOS 16 structure is 5456 bytes;
     `set_scan()` now accepts `req_len >= sizeof(struct apple80211_scan_request)` and copies
     the known prefix, so the Settings Wi-Fi panel scans neighbouring networks.
   - Toggling Wi-Fi off in Settings tore the interface down and up again; the re-join completed
     at 802.11 but data frames (DHCP/ARP) did not pass. `boundary_power()` now keeps the
     firmware association across the switch and only changes the software power state
     (`radio->powered`; `boundary_state()` reports IDLE while off, `lx_station_send()` refuses
     frames while off). Turning it back on resumes DHCP on the live association.
4. **Link state on soft toggle** (run `51912759601`, commit `13140ca`, kernel `c983af72…`):
   `boundary_power()` calls `lx_os_net_link(on ? 1 : 0)` so configd drops the IPv4 address and
   default route while off (fallback to `ue0`) and re-runs DHCP when turned back on.

Result on the release RAM image (`boot-opt4-release.img`, sha256 `3f8d285e…`, kernel
`c983af72…`, ADT `3f89931e…` unchanged):
- `THE NETWORK OF THE FILE IS JOINED` once, zero leave/re-join events; auth/assoc response
  accepted (247 bytes).
- Real DHCP lease (12h lease, router/DNS option = 192.168.5.1) on en0; default route and
  `State:/Network/Global/IPv4` primary interface = en0; `CFNetwork` HTTP GET to
  `http://www.baidu.com/` returns 200 (and again after a Settings Wi-Fi off/on cycle).
- Settings: Wi-Fi toggle On, connected network with check/lock/signal and IP configuration
  detail (Automatic / IP / subnet / router), nearby network list populated by scan; toggle
  Off shows Off and removes the en0 address/route (ue0 fallback), toggle On re-acquires DHCP.
- Rootfs notes: configd auto-created the Wi-Fi service (IPv4 DHCP) and it was moved first in
  `preferences.plist` ServiceOrder; `sweetdhcp` (IPConfiguration `setservice en0 DHCP`) and
  `sweet-wifinet.sh` (wait for real DHCP lease) are kept in the rootfs as helpers. The old
  static `192.168.5.222` fallback script is backed up on the phone under
  `/private/var/tmp/opt4-backup/sweet-wifinet.sh.static`.
- Known limitation: switching Wi-Fi off is a software switch (firmware association is kept
  to avoid the broken tear-down/re-join path); frames and the netstack link are down and the
  route is removed, but the radio still remains associated (extra idle power). True radio
  power-off/rejoin still needs a driver rebuild-path fix.
- Not verified: 5 GHz join, WPA3/SAE, hidden/non-ASCII SSIDs, reconnection after sleep,
  throughput, coexistence with cellular. The Settings main-page row shows the Wi-Fi arrow
  without an SSID text (panel and detail page show it correctly).

### Persistent flash update (2026-12-26 evening)

After the user observed that a normal reboot returned to the old persistent `boot` image
(`boot-0311-swapsync1.img`, RAM boots are temporary) and that the new rootfs made `wifid`
loop on the old kernel (65 min CPU, `swap_wait_timeouts=3`, visual glitches), the user
explicitly authorized flashing the release image. `fastboot flash boot` wrote
`boot-opt4-release.img` (`3f8d285e…`, kernel `c983af72…`); a normal persistent reboot then
verified the new bootargs (`sweetfb_swapsync=0 sweetfb_gpucopy=1 sweettouchms=4`),
association once / no leave, real DHCP lease on en0, default route and Global primary en0,
`cfhttp` HTTP 200, and low wifid/configd CPU (no crash loop). After the flash configd
regenerated the Wi-Fi service UUID; its service was moved first in `preferences.plist`
ServiceOrder and the persistent reboot re-verified en0 as primary. Old
`boot-0311-swapsync1.img` remains available for rollback; the user still has to eye-test
the gpucopy seam and hardware touch feel.

### 2026-12-27 evening: 5 GHz key-install crash isolated to WCN3990 firmware limitation

With the 5 GHz manual Join path fixed (900-byte `SET 20` parsing, 5 GHz rate table,
`lx_os_lock` retry lock scope), a 5 GHz WPA2-PSK join now passes authentication,
association, M1-M4 and reaches `WMI_VDEV_INSTALL_KEY`, but the WCN3990 firmware asserts
there:

- `wifi_no_keyinstall=1` skips the key install and the firmware does **not** crash
  (association + subsequent scans keep working, until the AP deauths for missing keys).
- `wifi_no_txbf=1`, `wifi_no_vht=1`, `wifi_no_ht=1`, 20 MHz (`wifi_wide=0`), and a
  fresh join with no prior 2.4 GHz association all still crash at key install
  (`MPSS changed ... wlan=0x2` → `firmware crashed!` → key install `-60`).
- The stock firmware is `WLAN.HL.3.0.c2-00350-QCAHLSWMTPLZ-1` (2021-05-06); this is an
  older WCN3990 WLAN firmware build. Similar 5 GHz key-install firmware crashes are
  publicly reported on other WCN3990 devices (OnePlus 5/6T, aarch64-laptops issue #51).
- Commit `2c7f468` (`need_ptk_4_way` forced for custom-stack station joins when
  `vif->cfg.assoc` is set; `WMI_TLV_VDEV_INSTALL_KEY_COMPLETE_EVENTID` completes
  `install_key_done`) was built (run `52114331650`, kernel `a5865d03…`) and RAM-tested;
  the new condition block is present in the kernel disassembly, yet 5 GHz still crashes.
  Missing `WMI_PEER_NEED_PTK_4_WAY` is therefore not the cause.
- Current persistent boot remains `boot-opt4-0314-wifi18rates-release.img`
  (`25b785d2…`, 2.4G auto-connect + DHCP + DNS verified); the experimental
  `boot-opt4-0315-5gfix-release.img` (`934bee32…`) is kept as an unflashed candidate.
  Next possible 5 GHz avenue (requires explicit approval) is evaluating a newer
  WCN3990 `wlanmdsp.mbn` (e.g. HL.3.0.2) or waiting for a verified driver/firmware fix;
  2.4 GHz WPA2-PSK remains the usable daily Wi-Fi path.

### 2026-12-27 evening: patch 0315 power-off halt test

RAM booted `boot-opt4-0314-poweroff-release.img` (`71a665d4…`), ran
`/var/jb/sbin/halt` at 21:21:11: launchd clean shutdown/unmount, host USB disconnected
21:21:16 and re-enumerated 1209:0001 at 21:21:26, booting back into the persistent
`0314-wifi18rates` bootargs. Since `if_down_all()` cuts the log path before
`PE_halt_restart` and USB VBUS stays present, this does not distinguish true PM8150
SHUTDOWN followed by charger auto-boot from the old PSCI SYSTEM_OFF fallback; 0315 is
left unverified/not flashed until a no-VBUS test or PMIC reset-reason diagnostic is done.
