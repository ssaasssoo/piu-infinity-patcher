# PIU Infinity 1.1 Modernization Patcher

A one-click Windows GUI and standalone Linux/WSL2 patcher that modernizes a user-provided **Classic Pump It Up Infinity 1.1** arcade HDD image (`.img`) to boot and play cleanly on modern UEFI/BIOS PCs.

It rebuilds only the operating system partition onto **Debian 12 (Bookworm)** + **Linux 6.1 LTS** (preserving XFS v4 compatibility for the untouched game/stats partitions) and adds selectable GPU drivers, low-latency 1000 Hz keyboard-to-PIUIO support, universal ALSA audio routing, USB profile support, and dual UEFI + Legacy BIOS boot.

> **Bring Your Own Image — No Game Assets Included**  
> This repository contains **zero** copyrighted game images, `.dat` archives, dongle keys (`infinity.key`), game binaries (`pump`, `microdog_emu`), legacy `.so` libraries, or HDD sector-56 dumps. Everything proprietary is extracted locally from your own input `.img` at patch time. Your original `.img` is **never modified**.

> **Disclaimer: 100% Vibecoded**  
> This entire project (patcher scripts, C hooks, Windows GUI, and documentation) was **entirely vibecoded** with AI assistance. It is provided as-is with no warranty — review the code before running it, keep backups of your original images and drives before flashing, and check [Testing Status & Compatibility](docs/TESTING_AND_COMPATIBILITY.md) for what has actually been verified on real hardware.

---

## Key Features
- **Native Windows GUI (`PIU-Infinity-Patcher.exe`)** — dark-mode WinForms app (`56 KB`, zero external runtime installs, built with Windows' built-in .NET Framework 4 compiler), drag-and-drop `.img` support, automatic WSL2 check/installer button, live progress bar, and ANSI-stripped color log viewer.
- **Standalone Linux / WSL2 Backend (`patch-piu-infinity.sh`)** — reproducible CLI with `--dry-run`, `--auto-deps`, optional local NVIDIA `.run` support, and automatic headless QEMU XFS v4 extraction fallback (works on WSL2 and Linux 6.6+ kernels).
- **Selectable GPU Driver Profiles** — Modern NVIDIA Open (`nvidia-open`), Legacy NVIDIA Proprietary (`nvidia-legacy`), and AMD/Intel Mesa (`mesa`).
- **Dynamic Compatibility Shim (`hooks/uname_hook.c`)** — spoofs `uname()`, guards `MemoryCardWorker` against modern `/sys/block/<dev>` symlinks, virtualizes `/dev/sda` sector 56 + `HDIO_GET_IDENTITY` from a locally extracted `sector56.bin`, and preserves `LD_PRELOAD` across `/proc/self/exe` re-execs.
- **1000 Hz Keyboard-to-PIUIO Hook (`hooks/piuio_kbd_hook.c`)** — detached `evdev` + `inotify` thread, lock-free atomic snapshot, exact `TIMER_ABSTIME` pacing, auto-repeat latch, and automatic hardware-first fallback (`PIUIO` → `LXIO` → keyboard).
- **Universal ALSA Audio Routing** — unmutes all playback channels across all cards, disables `Auto-Mute Mode`, self-tests candidates via `aplay`, and routes `hw:0,0` + `default` → `plug` → `dmix @ 48 kHz`.
- **USB Memory Card Profiles** — restores `vfat` `/etc/fstab` mountpoints for `/dev/sda`–`/dev/sdj` (both SATA and NVMe-only PCs) and auto-loads `usb-storage`, `uas`, `vfat`, `nls_cp437`, and `nls_iso8859-1`.
- **Dual-Boot GPT Output** — keeps original `p1`–`p4` sector offsets intact and adds `p5` (`1 MiB` BIOS boot) + `p6` (`126 MiB` FAT32 EFI System) with both `i386-pc` and standalone `BOOTX64.EFI` GRUB2.

---

## Hardware & Feature Status

| Area | Status | Notes |
|---|---|---|
| **Modern NVIDIA Open (`nvidia-open`, `580.95.05`)** | **Verified on Bare Metal** | Tested on RTX 4060 (Ada Lovelace) + i7-14700F, UEFI boot, dual-monitor DP + HDMI. Covers GTX 16xx / RTX 20–50. |
| **1000 Hz Keyboard Hook (`piuio_kbd_hook.so`)** | **Verified on Bare Metal** | 0.74 ms press / 1.05 ms release, 0 glitches across 10,044 polls in QEMU; confirmed responsive on bare metal. |
| **ALSA `dmix @ 48 kHz` Audio Routing** | **Verified on Bare Metal** | Confirmed on NZXT Relay USB headset + onboard ALC897 3.5mm jack. |
| **USB Profiles (FAT32)** | **Verified on Bare Metal** | Confirmed on 128 GB Kingston DataTraveler 3.0 (MBR FAT32 `0x0C`). |
| **UEFI Boot (`BOOTX64.EFI`)** | **Verified on Bare Metal + OVMF** | Requires UEFI Secure Boot disabled for NVIDIA kernel modules. |
| **Legacy NVIDIA Closed (`nvidia-legacy`, `580.95.05`)** | **Needs Bare-Metal Testing** | For Maxwell (GTX 750/900), Pascal (GTX 10xx), and Volta. Scripted with `--kernel-module-type=proprietary`. |
| **AMD / Intel Mesa (`mesa`)** | **Verified Build + QEMU; Needs Bare-Metal Testing** | Debian 12 Mesa 64+32-bit stack builds and launches `pump` cleanly in QEMU; needs testing on real AMD/Intel GPUs. |
| **NVMe-Only PCs (`/dev/sda` USB stick)** | **Needs Bare-Metal Testing** | `/dev/sda` & `/dev/sda1` entries added to `/etc/fstab`; needs confirmation alongside `uname_hook.so`. |
| **Physical PIUIO / LXIO Boards** | **Needs Bare-Metal Testing** | Auto-detection branches preserved in `/system/game.sh`; untested on physical boards under Linux 6.1. |
| **Legacy BIOS Boot (`i386-pc` + `EF02`)** | **Needs Bare-Metal Testing** | Installed cleanly in GPT output; bare-metal CSM/BIOS boot untested. |
| **Modded / Non-Standard Images** | **Untested** | Only standard Classic Infinity 1.1 images have been tested; modded or non-standard images have not been tested with this patcher. |

See [docs/TESTING_AND_COMPATIBILITY.md](docs/TESTING_AND_COMPATIBILITY.md) for full test details and log collection instructions.

---

## Quick Start

### Windows (GUI)
1. Double-click **`PIU-Infinity-Patcher.exe`** (or drag and drop your `.img` directly onto it).
2. Confirm **WSL2 Ready** in the top-right corner (or click **Install WSL2** if needed).
3. Select your **Input `.img`**, verify the **Output `.img`** path/free space, and choose your **GPU driver profile**.
4. Click **Validate (Dry-Run)** to verify image geometry safely, then click **Patch Image**.
5. Flash the generated `.img` to a 40+ GiB SSD/HDD with Rufus, BalenaEtcher, or `dd`. Remember to **disable UEFI Secure Boot** for NVIDIA profiles.

### Linux / WSL2 (CLI)
```bash
sudo bash patch-piu-infinity.sh \
  --input /path/to/infinity-1.1.img \
  --output /path/to/infinity-1.1-patched.img \
  --gpu nvidia-open \
  --auto-deps
```

---

## Documentation
- **[Architecture & Pipeline (`docs/ARCHITECTURE.md`)](docs/ARCHITECTURE.md)** — disk layouts, end-to-end build pipeline, QEMU XFS v4 fallback, and GUI architecture.
- **[Every Change Made & Why (`docs/CHANGES.md`)](docs/CHANGES.md)** — deep technical breakdown of every OS, kernel, GPU, hook, keyboard, audio, USB, and bootloader fix.
- **[Testing Status & Needs Testing (`docs/TESTING_AND_COMPATIBILITY.md`)](docs/TESTING_AND_COMPATIBILITY.md)** — what is verified, what still needs bare-metal testing (including legacy NVIDIA proprietary and AMD/Intel Mesa), known caveats, and how to collect logs.
- **[User & Flashing Guide (`docs/USAGE.md`)](docs/USAGE.md)** — step-by-step setup, CLI options, flashing, keyboard mapping, SSH/console access, and USB profiles.

---

## Default Controls & Console Login
- **P1 Panels:** `Q` (UL), `E` (UR), `S` (CN), `Z` (DL), `C` (DR)
- **P2 Panels:** Numpad `7`/`9`/`5`/`1`/`3` or `U`/`O`/`J`/`M`/`.`
- **Operator:** `F1`/`5` (Coin 1), `6` (Coin 2), `F2` (Test), `F3`/`9` (Service), `F4` (Clear)
- **Console / SSH (`Ctrl+Alt+F1`):** `root` / `piu` or `piu` / `piu` (passwordless `sudo`)

---

## Repository Layout
```text
piu-infinity-patcher/
├── PIU-Infinity-Patcher.exe     # Prebuilt native Windows GUI (.NET Framework 4 WinForms)
├── patch-piu-infinity.sh        # Core Linux / WSL2 modernization backend
├── hooks/
│   ├── uname_hook.c             # uname spoof, sysfs guard, runtime sector56.bin, execve hook
│   └── piuio_kbd_hook.c         # 1000 Hz evdev + inotify keyboard-to-PIUIO hook
├── src/
│   ├── PIUInfinityPatcher.cs    # WinForms GUI source (C# 5.0, zero external dependencies)
│   ├── app.manifest             # Per-Monitor V2 DPI & Win10/11 visual styles manifest
│   ├── app.ico                  # Multi-size 5-panel arcade icon
│   └── build.bat                # Rebuilds PIU-Infinity-Patcher.exe via built-in csc.exe
├── docs/
│   ├── ARCHITECTURE.md
│   ├── CHANGES.md
│   ├── TESTING_AND_COMPATIBILITY.md
│   └── USAGE.md
├── LICENSE
└── README.md
```

---

## License
Original patcher scripts, GUI code, C hooks, and documentation are licensed under the [MIT License](LICENSE). *Pump It Up* / *Pump It Up Infinity* are trademarks of Andamiro / Team Infinity.
