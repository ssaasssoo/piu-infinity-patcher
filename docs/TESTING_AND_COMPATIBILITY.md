# Testing Status, Compatibility & Needs Testing

This document clearly separates what has already been verified on real hardware from features and driver profiles that still need bare-metal community testing.

---

## Verified on Bare Metal

Reference test system:
- **CPU:** Intel Core i7-14700F
- **GPU:** NVIDIA GeForce RTX 4060 (Ada Lovelace, 8 GiB)
- **Displays:** Samsung Odyssey G5 (`DP-4`) + LG TV (`HDMI-0`)
- **Audio:** NZXT Relay Headset (USB) & motherboard Realtek ALC897 (`PCH`, 3.5mm)
- **Keyboard:** Geeky GK61 (`3532:c0c1`)
- **Storage:** Dual-boot GPT SSD (UEFI), `Secure Boot` disabled
- **USB Profile Stick:** 128 GB Kingston DataTraveler 3.0 (MBR Partition 1, Large FAT32 `0x0C`)

| Component | Result |
|---|---|
| `nvidia-open` (`580.95.05`) + 32-bit GLX | **PASS** — smooth 60 Hz gameplay on `DP-4` with dual-monitor setup |
| Dual-boot UEFI (`BOOTX64.EFI`) | **PASS** — bare-metal UEFI boot + OVMF QEMU boot (`Welcome to GRUB!`) |
| `uname_hook.so` (runtime `sector56.bin`) | **PASS** — SHA-256 matches input, `uname()` returns `2.6.32-5-686 i686`, `VIRTUAL_SDA_SEC56_MATCH=YES` |
| `piuio_kbd_hook.so` (1000 Hz `evdev`) | **PASS** — 0.74 ms press / 1.05 ms release latency, 0 glitches across 10,044 hold polls in QEMU; confirmed responsive on bare metal |
| ALSA `dmix @ 48 kHz` (`pcm.!hw` override) | **PASS** — working audio on NZXT USB headset and onboard ALC897 3.5mm |
| USB Profiles (`vfat` `/etc/fstab`) | **PASS** — profile detected and usable in-game |
| Patcher GUI (`PIU-Infinity-Patcher.exe`) | **PASS** — compiled 0 errors/warnings; `--self-test` passed WSL2 detection, Classic dry-run (`rc=0`, 100%), and truncated-image rejection (`rc=1`) |
| Patcher Backend E2E (`--gpu mesa`, QEMU) | **PASS** — full `debootstrap`, Linux `6.1.0-59-amd64`, Mesa, QEMU XFS v4 extraction, GPT, dual GRUB2, OVMF boot, `pump` loaded all 32-bit libs |

---

## Needs Bare-Metal Testing

The following configurations are implemented in the patcher and pass static/QEMU checks where applicable, **but have not yet been tested on matching physical hardware**:

### 1. Legacy NVIDIA Proprietary Drivers (`--gpu nvidia-legacy`)
- **Target GPUs:** Maxwell (`GTX 750`, `GTX 900` series), Pascal (`GTX 10` series), and Volta.
- **Implementation:** Uses `NVIDIA-Linux-x86_64-580.95.05.run` with `--kernel-module-type=proprietary`.
- **Important note:** Driver branch **`580.x` is the final NVIDIA branch supporting Maxwell, Pascal, and Volta**. Even older GPUs (Kepler `GTX 600/700`, Fermi) are **not** supported by `580.95.05` and would require an older legacy branch (e.g., `470.xx` or `390.xx`) which may also need kernel patches on Linux `6.1`.
- **What to test:**
  - Verify `/var/log/nvidia-installer.log` finishes without errors during patching.
  - Confirm `nvidia.ko` loads cleanly on boot and Xorg selects the NVIDIA GLX vendor (`/var/log/xoutput.log` and `/var/log/xoutputerror.log`).
  - Verify smooth 60 Hz frame pacing and no tearing/stutter during gameplay.

### 2. AMD Radeon & Intel UHD / Iris / Arc (`--gpu mesa`)
- **Target GPUs:** Modern AMD Radeon (`amdgpu`), Intel integrated UHD/Iris, and Intel Arc discrete GPUs.
- **Implementation:** Installs Debian 12 64-bit + 32-bit `libgl1-mesa-dri`, `libglx-mesa0`, `mesa-vulkan-drivers`, `xserver-xorg-video-amdgpu`, `xserver-xorg-video-intel`, `firmware-amd-graphics`, and uses `vblank_mode=1`.
- **Already verified:** Full E2E image build, UEFI OVMF boot, `pump` unpacking & loading all 32-bit shared libraries inside QEMU.
- **What to test:**
  - Confirm hardware acceleration (not `llvmpipe` software rendering) inside Xorg logs.
  - Check whether `640x480@60` exists on the connected monitor via `xrandr` or whether the `60.00 Hz` fallback kicks in cleanly.
  - Check frame pacing / input-to-display latency with `vblank_mode=1` (some AMD/Intel drivers may prefer `MESA_GL_VERSION_OVERRIDE` or `TearFree` in Xorg if tearing occurs).
  - Verify AMD onboard audio (`HD-Audio Generic`) is picked properly by `/var/log/pump_audio.log` (especially avoiding AMD GPU HDMI audio on the same `Generic` driver name — check `aplay -l` if audio goes to HDMI instead of 3.5mm!).
  - Older AMD/Intel GPUs may benefit from `firmware-linux-nonfree` or a newer backported Mesa if Arc/RDNA3/RDNA4 requires newer firmware than Debian 12 ships.

### 3. NVMe-Only PCs (No SATA Drives) + USB Profiles
- **Change made:** Added `/dev/sda` and `/dev/sda1` → `/mnt/sda` to `/etc/fstab` because on PCs with only NVMe internal drives (`/dev/nvme0n1`), the first plugged-in USB stick enumerates as `/dev/sda`.
- **What to test:** Confirm StepMania's `MemoryCardWorker` detects and mounts a FAT32 USB stick at `/dev/sda1` cleanly while `uname_hook.so` intercepts `open("/dev/sda")` for sector 56. (Partition `/dev/sda1` has a different path string than `/dev/sda`, so it should pass through cleanly — needs bare-metal confirmation.)

### 4. Physical PIUIO (`0547:1002`) & LXIO (`0d2f:*`) Arcade Boards
- **Implementation:** `/system/game.sh` checks `lsusb` in priority order: real PIUIO (`0547:1002`) → LXIO (`0d2f`, preloading `piuio_hook.so`) → keyboard (`piuio_kbd_hook.so`).
- **What to test:** Verify pad polling, lights/lamps, coin/test/service switches, and latency on real cabinets and LXIO-equipped setups under Linux `6.1`.
- **Note:** Newer LXIO revisions (`0d2f:1020` / `0d2f:1040`) may need `lxio2piuio.so` instead of `piuio_hook.so`.

### 5. Legacy BIOS (Non-UEFI / CSM) Bare-Metal Boot
- **Implementation:** GPT `p5` (`EF02` BIOS boot) + `grub-install --target=i386-pc` is installed in every patched image.
- **What to test:** Confirm a motherboard booted in Legacy BIOS / CSM mode loads GRUB2 and boots Debian 12 cleanly from a GPT disk (some very old BIOSes behave quirkily with GPT disks unless `pmbr_boot` flag is set).

### 6. Monitors, TVs & High-Refresh Displays
- **What to test:** Displays without a `640x480@60` EDID mode (many 1440p/4K monitors, ultrawides, or TVs) fall back to the first `60.00 Hz` mode reported by `xrandr`. Verify scaling/aspect ratio and audio/video sync.

### 7. Other Audio Interfaces & Multiple USB Devices
- **What to test:** On systems with multiple USB audio devices (e.g., USB webcam mic + USB headset, or USB dock + USB DAC), the first `/proc/asound/card*/usbid` device wins — check `/var/log/pump_audio.log` if the wrong USB card is selected.

### 8. Truncated or Heavily Modded Images
- Currently **out of scope** for this automated patcher and safely rejected during validation when an image has partitions extending past EOF or non-standard partition/key layouts.

---

## How to Collect Diagnostic Logs on a Test System

Switch to a console (`Ctrl+Alt+F1`) or connect via SSH (`root`/`piu` or `piu`/`piu`) and inspect or tar up the logs:

```bash
ls -la /var/log/pump_*.log /var/log/microdog.log /var/log/xoutput*.log
cat /var/log/pump_io.log
cat /var/log/pump_audio.log
cat /var/log/pump_exit.log
tail -n 60 /var/log/xoutputerror.log
tail -n 30 /var/log/microdog.log
```

For AMD/Intel Mesa testing, also check:
```bash
lspci -nnk | grep -A3 -E 'VGA|3D|Display'
DISPLAY=:0 xrandr --query
aplay -l
```

For NVIDIA legacy testing, also check:
```bash
lsmod | grep nvidia
tail -n 60 /var/log/nvidia-installer.log
```
