# User & Flashing Guide

## Prerequisites
1. **Your own Classic Pump It Up Infinity 1.1 MBR `.img`** (~40 GiB). Only standard Classic Infinity 1.1 images have been tested; modded or non-standard images are untested.
2. **Disk Space:**
   - Output drive: `input_size + 512 MiB` (~41 GiB free for a 40 GiB image).
   - Native Linux build workspace (`/var/tmp` by default): ~7 GiB free.
3. **Internet Connection** during patching (downloads Debian 12 Bookworm packages and, for NVIDIA profiles, the ~378 MiB `.run` driver installer — or pass a local `.run` file).
4. **OS Environment:**
   - **Windows 10/11:** WSL2 with a Linux distro (e.g., Ubuntu). `PIU-Infinity-Patcher.exe` checks WSL2 status on launch and offers a one-click **Install WSL2** button if missing.
   - **Linux:** Any modern Debian/Ubuntu x86_64 machine.

---

## Option A: Windows GUI (`PIU-Infinity-Patcher.exe`)

1. Double-click **`PIU-Infinity-Patcher.exe`** — or drag and drop your `.img` file directly onto the `.exe` or open window.
2. Check the **WSL2 status pill** in the top-right corner:
   - Green (`WSL2 Ready`): good to go.
   - Amber (`WSL2 Not Installed`): click **Install WSL2**, reboot when prompted, launch Ubuntu once to finish setup, then click **Recheck**.
3. Pick your **Input `.img`** and confirm the **Output `.img`** path (the default is `<name>-patched-<gpu>.img` in the same folder). The free-space indicator confirms whether the target drive has enough space.
4. Select your **Target GPU Driver Profile**:
   - **Modern NVIDIA (Open):** GTX 16xx, RTX 20 / 30 / 40 / 50 series *(recommended)*.
   - **Legacy NVIDIA (Closed):** GTX 750/900 (Maxwell), GTX 10xx (Pascal), Volta.
   - **AMD / Intel (Mesa):** Radeon and Intel UHD / Iris / Arc.
5. *(Optional)* **Local NVIDIA `.run`:** Leave blank to auto-download `NVIDIA-Linux-x86_64-580.95.05.run` (~378 MiB, cached in WSL at `/var/cache/piu-infinity-patcher/`). Only browse to a local `.run` file if you want to skip downloading or test a different driver version.
6. Click **Validate (Dry-Run)** to verify partition layout, UUIDs, sector 56, and free space without writing anything.
7. Click **Patch Image** (typically takes ~10–20 minutes depending on internet and disk speed). Watch the live progress bar and color-coded log.
8. When complete, click **Open Output Folder**.

### Rebuilding the GUI from Source
Requires no SDK install — uses Windows' built-in .NET Framework 4 compiler (`csc.exe`):
```bat
src\build.bat
```

---

## Option B: Linux / WSL2 CLI (`patch-piu-infinity.sh`)

```bash
sudo bash patch-piu-infinity.sh \
  --input /path/to/infinity-1.1.img \
  --output /path/to/infinity-1.1-patched.img \
  --gpu nvidia-open \
  --auto-deps
```

### All CLI Options
| Flag | Description |
|---|---|
| `--input <path>` | Path to original Classic PIU Infinity 1.1 `.img` |
| `--output <path>` | Output path for new patched `.img` (never allowed to match `--input`) |
| `--gpu <profile>` | `nvidia-open`, `nvidia-legacy`, or `mesa` |
| `--nvidia-version <ver>` | NVIDIA Linux driver version (default: `580.95.05`) |
| `--nvidia-run <path>` | Use a local `.run` installer file instead of downloading |
| `--work-dir <path>` | Temporary build workspace on a native Linux filesystem (default: `/var/tmp`) |
| `--auto-deps` | Automatically install missing Debian/Ubuntu host tools via `apt-get` |
| `--dry-run` | Validate image geometry, UUIDs, sector 56, and free space, then exit |
| `--keep-work` | Preserve temp workspace for debugging |

---

## Flashing to a Drive

Flash the generated `.img` to a **dedicated SSD/HDD (40 GiB or larger)**:
- **Windows:** **Rufus** or **BalenaEtcher**
- **Linux:**
  ```bash
  sudo dd if=/path/to/infinity-1.1-patched.img of=/dev/sdX bs=4M status=progress conv=fsync
  ```
  *(Double-check `/dev/sdX` carefully before running `dd`!)*

---

## First Boot Checklist
1. **Disable UEFI Secure Boot** in your motherboard BIOS when using `nvidia-open` or `nvidia-legacy` (the compiled kernel modules are unsigned).
2. Select the flashed drive in your BIOS boot menu (UEFI entry).
3. Wait for GRUB2 (3-second timeout) → Linux `6.1` → `piu-infinity.service` → Pump It Up Infinity launches automatically on `vt2`.
4. **USB Profiles:** Format a USB flash drive as **FAT32** (MBR Partition 1). Drives larger than 32 GB formatted with a "Large FAT32" tool also work.

---

## Default Keyboard Bindings & Console Access

Active automatically whenever no PIUIO (`0547:1002`) or LXIO (`0d2f:*`) board is connected:

| Function | Primary Keys | Alternate Keys |
|---|---|---|
| **P1** UL / UR / CN / DL / DR | `Q` / `E` / `S` / `Z` / `C` | — |
| **P2** UL / UR / CN / DL / DR | Numpad `7` / `9` / `5` / `1` / `3` | `U` / `O` / `J` / `M` / `.` |
| **Coin 1 / Coin 2** | `F1` / `6` | `5` (Coin 1) |
| **Test / Service / Clear** | `F2` / `F3` / `F4` | `9` (Service) |

**Console / SSH logins (`Ctrl+Alt+F1`):**
- `root` / `piu`
- `piu` / `piu` (passwordless `sudo`)
