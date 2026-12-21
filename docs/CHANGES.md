# Detailed Changelog: Every Image Change & Why

This document catalogs every modification applied to a Classic Pump It Up Infinity 1.1 HDD image, the underlying root cause it solves, and the exact files involved.

---

## 1. Operating System & Kernel Upgrade
**Change:** Replace the original 2010 Debian 6 (Squeeze, 32-bit `i686`, Linux `2.6.32-5-686`) `p1` (`sys`) partition with **Debian 12 (Bookworm, `amd64` + `i386` multiarch)** running **Linux `6.1.x-amd64`**.

**Why:**
- Linux `2.6.32` lacks support for modern NVIDIA GPUs (Maxwell through Blackwell), modern AMD/Intel graphics, NVMe storage, xHCI (USB 3.x), modern Realtek/Intel/AMD audio codecs, and modern USB audio headsets.
- **Why Linux `6.1 LTS` specifically:** The original `/game` (`p2`) and `/stats` (`p4`) partitions use **XFS v4 (`crc=0`)**. Linux `6.1 LTS` retains `CONFIG_XFS_SUPPORT_V4=y`, allowing the game and stats partitions to stay completely untouched. Newer kernels (Linux `6.6+` / Debian 13+) drop or disable XFS v4 support by default.
- **`i386` multiarch + `/system/legacy-libs`:** `pump` is a closed-source 32-bit `i386` ELF binary linked against obsolete Debian 6 shared libraries removed from Debian 12. The patcher extracts `libpng12.so.0`, `libgcrypt.so.11`, and `libGLEW.so.1.5` from the user's own original `p1` into `/system/legacy-libs/` and registers it via `/etc/ld.so.conf.d/piu-legacy.conf` (and `LD_LIBRARY_PATH`).

---

## 2. GPT Conversion & Dual UEFI + Legacy BIOS Boot
**Change:** Convert the image from MBR to GPT (`sgdisk -g`), keep `p1`–`p4` sector offsets untouched, add `p5` (`1 MiB`, `EF02` BIOS boot) and `p6` (`126 MiB`, `EF00` FAT32 `EFI`) in the existing `128 MiB` front gap, and install both `grub-install --target=i386-pc` and standalone `grub-mkstandalone -O x86_64-efi` (`BOOTX64.EFI`).

**Why:**
- Most modern motherboards disable Legacy BIOS/CSM by default and only boot UEFI GPT disks.
- Keeping both `i386-pc` and `BOOTX64.EFI` lets the same flashed drive boot on both older arcade/CSM PCs and modern UEFI systems.
- Using `root=UUID=<SYS_UUID>` in GRUB and UUID entries in `/etc/fstab` prevents boot failures regardless of whether the drive is attached via SATA, USB enclosure, or alongside NVMe drives.
- A Recovery/Verbose GRUB menu entry (`single`, without `quiet`) is included for easy troubleshooting.

---

## 3. GPU Drivers, Xorg & Low-Latency OpenGL
**Change:** Install one of three selectable GPU profiles, write `/system/xorg.conf`, and configure display & GL environment variables in `/system/game.sh`.

| Profile | Driver Stack | Kernel Flags |
|---|---|---|
| `nvidia-open` | NVIDIA `580.95.05` (`--kernel-module-type=open`) + 32-bit GLX | `nvidia-drm.modeset=1 nouveau.modeset=0` |
| `nvidia-legacy` | NVIDIA `580.95.05` (`--kernel-module-type=proprietary`) + 32-bit GLX | `nvidia-drm.modeset=1 nouveau.modeset=0` |
| `mesa` | Debian 12 `amdgpu`/`intel`/`vesa`/`fbdev` + 64/32-bit Mesa DRI/GLX/Vulkan | *(default)* |

**Why:**
- The original image's ancient proprietary NVIDIA driver cannot initialize modern GPUs.
- NVIDIA's open kernel modules only support **Turing and newer** (GTX 16xx, RTX 20/30/40/50); **Maxwell, Pascal, and Volta** (GTX 750/900/10xx) require the **proprietary** flavor — branch `580.x` is the final branch supporting those architectures.
- `--install-compat32-libs --compat32-libdir=/usr/lib/i386-linux-gnu` is required because `pump` is a 32-bit OpenGL application.
- `/etc/modprobe.d/nvidia-piu.conf` blacklists `nouveau` and enables `nvidia-drm modeset=1 fbdev=1` and `NVreg_PreserveVideoMemoryAllocations=1`.
- **Generic `/system/xorg.conf`:** No PCI `BusID` or monitor model is hardcoded, so the image moves freely between GPUs. `DontZap`, `DontZoom`, and DPMS/blanking off prevent screen sleep mid-song. For NVIDIA, `TripleBuffer FALSE` + PowerMizer max performance minimize frame latency.
- **OpenGL timing vars (`game.sh`):** `__GL_SYNC_TO_VBLANK=1`, `__GL_MaxFramesAllowed=1`, `__GL_THREADED_OPTIMIZATIONS=0`, `__GL_YIELD="USLEEP"`, `__GL_GSYNC_ALLOWED=0`, `__GL_VRR_ALLOWED=0` (and `vblank_mode=1` for Mesa).
- **Dynamic `xrandr` selection (`game.sh`):** Prefers the primary connected output, else first `DP-*` output, else first connected output; disables secondary monitors (preventing dual-monitor XRandR 1.1 mode glitches); requests `640x480@60` with fallback to the first `60.00 Hz` mode.

---

## 4. Compatibility Shim (`hooks/uname_hook.c` → `uname_hook.so`)
Preloaded on every launch of `pump`, providing four targeted fixes:

1. **`uname()` Spoofing**
   - Returns `Linux` / `infinity` / `2.6.32-5-686` / `#1 SMP Mon Jan 16 16:04:25 UTC 2012` / `i686`.
   - **Why:** MicroDog 4.0 license/dongle challenge hashes depend on the original Debian 6 kernel string. Without spoofing, `pump` fails dongle validation on Linux `6.1`.

2. **`readlink()` / `readlinkat()` Sysfs Guard**
   - Returns `EINVAL` for `/sys/block/<dev>` symlinks that do not contain `/usb` or have fewer than 7 `/` characters.
   - **Why:** StepMania's `MemoryCardWorker` assumes legacy sysfs symlink depth and segfaults on modern non-USB/short `/sys/block/` paths (e.g., NVMe, virtual disks, loop devices).

3. **Runtime `/dev/sda` Sector 56 & `HDIO_GET_IDENTITY` Virtualization**
   - Loads the 512-byte `/system/crack/sector56.bin` (extracted dynamically from the user's own input `.img` at byte offset `28672`).
   - Intercepts `open`/`open64("/dev/sda")`, `lseek`/`lseek64`, `read`/`pread`/`pread64`, `write`, `close`, and `ioctl(HDIO_GET_IDENTITY)` (`0x030d`) to serve the original arcade HDD identity and sector 56 data in memory without touching the physical disk.
   - **Why:** Allows the game to boot from NVMe drives, SSDs, GPT disks (where sector 56 holds GPT partition entries!), or shared dual-boot drives without overwriting real partition metadata or requiring a specific Seagate HDD model.

4. **`execve("/proc/self/exe")` `LD_PRELOAD` Preservation**
   - Re-injects the active `LD_PRELOAD` string (falling back to `/system/crack/uname_hook.so`) when StepMania's handler re-execs `/proc/self/exe` without `LD_PRELOAD` in `envp`.
   - **Why:** Prevents hooks from silently dropping after a self-re-exec.

---

## 5. 1000 Hz Keyboard-to-PIUIO Hook (`hooks/piuio_kbd_hook.c` → `piuio_kbd_hook.so`)
**Change:** Inject a virtual `0547:1002` PIUIO USB device into `libusb-0.1` calls when no real PIUIO or LXIO board is detected, backed by a dedicated `evdev` + `inotify` thread and `TIMER_ABSTIME` pacing.

**Why (root causes solved):**
- Naive keyboard hooks synchronously close and rescan `/dev/input/event*` on a timer (causing multi-second freezes/missed taps) and never throttle `usb_control_msg(0xC0)` (causing ~448,000 polls/sec that starve the game/audio threads).
- Key auto-repeat (`EV_KEY value=2`) causes phantom release/re-press glitches on long holds.
- **How our rewrite fixes all three:**
  - Detached reader thread uses `poll()` + `inotify` (hot-plug aware, 0.0% idle CPU) and updates a lock-free atomic `uint64_t` bitmask.
  - `EV_KEY value=2` stays latched down (`next = (value == 0) ? 0 : 1`) and `xset r off` disables X11 key repeat.
  - `usb_control_msg(0xC0)` takes a tear-free per-cycle snapshot on mux `0` and paces via `clock_nanosleep(CLOCK_MONOTONIC, TIMER_ABSTIME)` at **`250 µs`** per mux (**exact `1000 Hz`** 4-mux scan rate).
  - Automatically detects any keyboard exposing `KEY_Q` + `KEY_S` (no hardcoded device name or `leds` parsing bug).
  - Hardware priority in `/system/game.sh`: Real PIUIO (`0547:1002`) → LXIO (`0d2f` via `piuio_hook.so`) → Keyboard (`piuio_kbd_hook.so`).

---

## 6. Universal ALSA Audio Routing (`/system/game.sh`)
**Change:**
1. Unmute every playback mixer control (excluding `*Mic*`, `*Capture*`, `*Beep*`, `*Loopback*`, `*Input*`, `*Auto-Mute*`) across all ALSA cards and set `'Auto-Mute Mode' Disabled`.
2. Dynamically generate `/etc/asound.conf` overriding **both** `pcm.!default` **and** `pcm.!hw` to route through `plug` → `dmix @ 48000 Hz`.
3. Probe candidates in priority order and verify each via `dd if=/dev/zero ... | timeout 2 aplay -D hw:0,0 -f S16_LE -c 2 -r 44100` (`tuned` `period_time 5000`/`buffer_time 20000` first, then `relaxed` fallback):
   1. Any USB audio headset / DAC (detected via `/proc/asound/card*/usbid`).
   2. Onboard motherboard analog (`PCH`, `Generic`, `Intel`, `SB`, `ALC`).
   3. First remaining non-NVIDIA / non-HDMI card.
   4. Card `0` final fallback.
4. Log full card listing and selection result to `/var/log/pump_audio.log`.

**Why:**
- `pump` ignores ALSA `default` and opens **`hw:0,0` directly** in `MMAP_INTERLEAVED @ 44100 Hz` (`period_size 64`, `buffer_size 512`).
- On modern PCs, `card 0` is often GPU HDMI audio or a 48 kHz-only USB headset/DAC, causing silent failure. Overriding `pcm.!hw` cleanly intercepts `hw:0,0`, resamples `44100 → 48000 Hz` via `plug`, and keeps latency low via `dmix`.
- Disabling `Auto-Mute Mode` ensures both rear motherboard and front-panel 3.5mm jacks output audio.

---

## 7. USB Memory Card Profiles
**Change:**
- Create `/mnt/sda`–`/mnt/sdj` and add 20 `vfat` entries in `/etc/fstab` (`/dev/sda`–`/dev/sdj` and `/dev/sda1`–`/dev/sdj1`, `defaults,noauto,noexec,noatime`).
- Add `/etc/modules-load.d/piu-usb.conf` loading `usb-storage`, `uas`, `vfat`, `nls_cp437`, and `nls_iso8859-1`.
- Set `usbcore.autosuspend=-1` on the kernel command line.

**Why:**
- StepMania's `MemoryCardDriverThreaded_Linux` expects pre-declared `/etc/fstab` `vfat` mountpoints under `/mnt/sd*`.
- Including `/dev/sda` and `/dev/sda1` in addition to `sdb`–`sdj` ensures NVMe-only PCs (where the first plugged-in USB stick becomes `/dev/sda`) also mount profiles.

---

## 8. Systemd Autostart, CPU Governor & Diagnostics
**Change:**
- `/etc/systemd/system/piu-infinity.service` launches `/system/startup.sh` automatically on boot (restarting up to 3 times per 60s).
- `/system/startup.sh` switches to `vt2`, sets all CPU scaling governors to `performance`, runs non-fatal `rmmod ehci_hcd` (never touching `xhci_hcd`), ensures `/stats/MK9` exists, loads GPU/input modules, and execs `xinit /system/game.sh`.
- Restores self-deleting `pump` binary from `pump.bak` before each launch and starts `./microdog_emu infinity.key`, waiting up to 2s for `/var/run/microdog/u.daemon`.
- Records lightweight diagnostic logs:
  - `/var/log/pump_audio.log`
  - `/var/log/pump_io.log`
  - `/var/log/pump_stdout.log` & `/var/log/pump_stderr.log`
  - `/var/log/pump_exit.log`
  - `/var/log/microdog.log`
  - `/var/log/xoutput.log` & `/var/log/xoutputerror.log`
  - `/var/log/nvidia-installer.log` (NVIDIA profiles)
- Adds `root` / `piu` and `piu` / `piu` (passwordless `sudo`) console/SSH accounts.
