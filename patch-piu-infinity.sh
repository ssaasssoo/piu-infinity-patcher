#!/usr/bin/env bash
set -Eeuo pipefail

# =============================================================================
# Pump It Up Infinity 1.1 — One-Click Modernization Patcher
# Rebuilds the system partition onto Debian 12 (Linux 6.1, XFS v4 compatible)
# with selectable GPU drivers (NVIDIA Open, NVIDIA Legacy, or AMD/Intel Mesa),
# dynamic HDD serial/sector-56 virtualization, 1000 Hz keyboard-to-PIUIO hook,
# universal ALSA audio routing, USB profile support, and dual UEFI + BIOS boot.
#
# The original input .img is NEVER modified.
# =============================================================================

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
HOOKS_DIR="${SCRIPT_DIR}/hooks"

INPUT=""
OUTPUT=""
GPU_MODE=""
NVIDIA_VER="580.95.05"
NVIDIA_RUN=""
WORK_DIR_OPT=""
AUTO_DEPS=0
DRY_RUN=0
KEEP_WORK=0

WORK=""
IN_LOOP=""
OUT_LOOP=""
SYS_MNT=""
OUT_MNT=""
ORIG_MNT=""
CHROOT_BOUND_DIR=""

log()  { printf '\n\033[1;36m[INFO]\033[0m %s\n' "$*"; }
ok()   { printf '\033[1;32m[ OK ]\033[0m %s\n' "$*"; }
warn() { printf '\033[1;33m[WARN]\033[0m %s\n' "$*" >&2; }
die()  { printf '\033[1;31m[ERR ]\033[0m %s\n' "$*" >&2; exit 1; }

usage() {
    cat << 'EOF'
Usage: patch-piu-infinity.sh [OPTIONS]

Options:
  --input <path>           Path to original Classic Pump It Up Infinity 1.1 .img
  --output <path>          Output path for new patched .img (default: <stem>-patched-<gpu>.img)
  --gpu <profile>          GPU driver profile:
                             nvidia-open    GTX 16xx, RTX 20/30/40/50 (recommended)
                             nvidia-legacy  GTX 750/900 (Maxwell), GTX 10xx (Pascal), Volta
                             mesa           AMD Radeon / Intel UHD, Iris, Arc
  --nvidia-version <ver>   NVIDIA Linux driver version (default: 580.95.05)
  --nvidia-run <path>      Use a local NVIDIA-Linux-x86_64-<ver>.run file (skip download)
  --work-dir <path>        Temporary build directory on a native Linux filesystem
                           (default: auto-created under /var/tmp)
  --auto-deps              Install missing Debian/Ubuntu host tools via apt-get
  --dry-run                Validate input image, geometry, UUIDs & free space, then exit
  --keep-work              Keep temporary build directory on exit (for debugging)
  -h, --help               Show this help message
EOF
}

# ---- Mount / Loop Cleanup ---------------------------------------------------
umount_safe() {
    local target="$1"
    if [ -n "$target" ] && mountpoint -q "$target" 2>/dev/null; then
        umount -R "$target" 2>/dev/null || umount -l "$target" 2>/dev/null || true
    fi
}

unbind_chroot() {
    local dir="$1"
    if [ -z "$dir" ]; then
        return
    fi
    for sub in dev/pts dev proc sys; do
        umount_safe "${dir}/${sub}"
    done
    if [ "$CHROOT_BOUND_DIR" = "$dir" ]; then
        CHROOT_BOUND_DIR=""
    fi
}

cleanup() {
    local rc=$?
    set +e
    if [ -n "$CHROOT_BOUND_DIR" ]; then
        unbind_chroot "$CHROOT_BOUND_DIR"
    fi
    if [ -n "$OUT_MNT" ]; then
        umount_safe "${OUT_MNT}/boot/efi"
        umount_safe "$OUT_MNT"
    fi
    if [ -n "$SYS_MNT" ]; then
        umount_safe "$SYS_MNT"
    fi
    if [ -n "$ORIG_MNT" ]; then
        umount_safe "$ORIG_MNT"
    fi
    if [ -n "$OUT_LOOP" ]; then
        losetup -d "$OUT_LOOP" 2>/dev/null || true
        OUT_LOOP=""
    fi
    if [ -n "$IN_LOOP" ]; then
        losetup -d "$IN_LOOP" 2>/dev/null || true
        IN_LOOP=""
    fi
    if [ -n "$WORK" ] && [ -d "$WORK" ]; then
        if [ "$KEEP_WORK" -eq 1 ]; then
            warn "Keeping work directory as requested: $WORK"
        else
            rm -rf "$WORK"
        fi
    fi
    exit "$rc"
}
trap cleanup EXIT INT TERM

# ---- Parse CLI Arguments ----------------------------------------------------
while [ $# -gt 0 ]; do
    case "$1" in
        --input)          INPUT="${2:-}"; shift 2 ;;
        --output)         OUTPUT="${2:-}"; shift 2 ;;
        --gpu)            GPU_MODE="${2:-}"; shift 2 ;;
        --nvidia-version) NVIDIA_VER="${2:-}"; shift 2 ;;
        --nvidia-run)     NVIDIA_RUN="${2:-}"; shift 2 ;;
        --work-dir)       WORK_DIR_OPT="${2:-}"; shift 2 ;;
        --auto-deps)      AUTO_DEPS=1; shift ;;
        --dry-run)        DRY_RUN=1; shift ;;
        --keep-work)      KEEP_WORK=1; shift ;;
        -h|--help)        usage; exit 0 ;;
        *) die "Unknown option: $1 (use --help for usage)" ;;
    esac
done

# Interactive prompts if run directly in a terminal without required options
if [ -z "$INPUT" ] && [ -t 0 ]; then
    read -r -p "Path to original Classic Pump It Up Infinity 1.1 .img: " INPUT
fi
[ -n "$INPUT" ] || die "Missing --input <path>. Use --help for usage."

if [ -z "$GPU_MODE" ]; then
    if [ -t 0 ]; then
        cat << 'MENU'

Select GPU driver profile:
  1) nvidia-open    Modern NVIDIA (GTX 16xx, RTX 20/30/40/50) [Recommended]
  2) nvidia-legacy  Legacy NVIDIA (GTX 750/900 Maxwell, GTX 10xx Pascal, Volta)
  3) mesa           AMD Radeon / Intel UHD, Iris, Arc
MENU
        read -r -p "Choice [1-3, default 1]: " gpu_choice
        case "${gpu_choice:-1}" in
            1|nvidia-open)   GPU_MODE="nvidia-open" ;;
            2|nvidia-legacy) GPU_MODE="nvidia-legacy" ;;
            3|mesa)          GPU_MODE="mesa" ;;
            *) die "Invalid GPU selection: $gpu_choice" ;;
        esac
    else
        GPU_MODE="nvidia-open"
    fi
fi

case "$GPU_MODE" in
    nvidia-open|nvidia-legacy|mesa) ;;
    *) die "Invalid --gpu value '$GPU_MODE'. Expected: nvidia-open | nvidia-legacy | mesa" ;;
esac

# Check hook source files exist
[ -f "${HOOKS_DIR}/uname_hook.c" ] || die "Missing ${HOOKS_DIR}/uname_hook.c"
[ -f "${HOOKS_DIR}/piuio_kbd_hook.c" ] || die "Missing ${HOOKS_DIR}/piuio_kbd_hook.c"

# Require root (re-exec via sudo when available)
if [ "${EUID}" -ne 0 ]; then
    if command -v sudo >/dev/null 2>&1; then
        args=(--input "$INPUT" --gpu "$GPU_MODE" --nvidia-version "$NVIDIA_VER")
        [ -n "$OUTPUT" ]       && args+=(--output "$OUTPUT")
        [ -n "$NVIDIA_RUN" ]   && args+=(--nvidia-run "$NVIDIA_RUN")
        [ -n "$WORK_DIR_OPT" ] && args+=(--work-dir "$WORK_DIR_OPT")
        [ "$AUTO_DEPS" -eq 1 ] && args+=(--auto-deps)
        [ "$DRY_RUN" -eq 1 ]   && args+=(--dry-run)
        [ "$KEEP_WORK" -eq 1 ] && args+=(--keep-work)
        exec sudo -E bash "${BASH_SOURCE[0]}" "${args[@]}"
    fi
    die "This script must run as root."
fi

# Resolve input/output paths
[ -f "$INPUT" ] || die "Input image not found or not a regular file: $INPUT"
INPUT="$(realpath "$INPUT")"

if [ -z "$OUTPUT" ]; then
    in_dir="$(dirname "$INPUT")"
    in_base="$(basename "$INPUT")"
    in_stem="${in_base%.img}"
    OUTPUT="${in_dir}/${in_stem}-patched-${GPU_MODE}.img"
fi
out_dir="$(dirname "$OUTPUT")"
mkdir -p "$out_dir"
OUTPUT="$(realpath -m "$OUTPUT")"

if [ "$INPUT" = "$OUTPUT" ]; then
    die "Refusing to overwrite the input image! Specify a different --output path."
fi

if [ -n "$NVIDIA_RUN" ]; then
    [ -f "$NVIDIA_RUN" ] || die "Specified --nvidia-run file does not exist: $NVIDIA_RUN"
    NVIDIA_RUN="$(realpath "$NVIDIA_RUN")"
fi

# ---- Host Dependency Check --------------------------------------------------
check_deps() {
    local required=(debootstrap sgdisk sfdisk mkfs.ext4 mkfs.vfat e2fsck blkid losetup dd curl python3 qemu-system-x86_64)
    local missing=()
    for cmd in "${required[@]}"; do
        if ! command -v "$cmd" >/dev/null 2>&1; then
            missing+=("$cmd")
        fi
    done

    if [ "${#missing[@]}" -eq 0 ]; then
        ok "All required host tools are installed."
        return 0
    fi

    warn "Missing host tools: ${missing[*]}"
    if [ "$DRY_RUN" -eq 1 ]; then
        warn "Dry-run continuing; install missing tools before building."
        return 0
    fi

    if [ "$AUTO_DEPS" -eq 1 ] && command -v apt-get >/dev/null 2>&1; then
        log "Installing missing host dependencies via apt-get..."
        export DEBIAN_FRONTEND=noninteractive
        apt-get update
        apt-get install -y --no-install-recommends \
            debootstrap gdisk util-linux e2fsprogs dosfstools curl python3 qemu-system-x86
        local still_missing=()
        for cmd in "${required[@]}"; do
            command -v "$cmd" >/dev/null 2>&1 || still_missing+=("$cmd")
        done
        if [ "${#still_missing[@]}" -gt 0 ]; then
            die "Still missing host tools after apt-get: ${still_missing[*]}"
        fi
        ok "Host dependencies installed."
    else
        die "Install missing tools first, e.g.: sudo apt-get update && sudo apt-get install -y debootstrap gdisk util-linux e2fsprogs dosfstools curl python3 qemu-system-x86 (or re-run with --auto-deps)."
    fi
}

log "Checking host dependencies..."
check_deps

# ---- Prepare Native Linux Work Directory ------------------------------------
if [ -n "$WORK_DIR_OPT" ]; then
    mkdir -p "$WORK_DIR_OPT"
    WORK_PARENT="$(realpath "$WORK_DIR_OPT")"
else
    WORK_PARENT="/var/tmp"
    mkdir -p "$WORK_PARENT"
fi

WORK_FSTYPE="$(df -PT "$WORK_PARENT" | awk 'NR==2{print $2}')"
case "$WORK_FSTYPE" in
    9p|drvfs|ntfs|ntfs3|fuseblk|vfat|exfat|cifs|smbfs)
        die "Work directory '$WORK_PARENT' is on filesystem type '$WORK_FSTYPE', which does not support full Linux permissions/symlinks/device nodes required by debootstrap. Pass --work-dir pointing to a native Linux filesystem (e.g. /var/tmp)."
        ;;
esac

if [ "$DRY_RUN" -eq 0 ]; then
    WORK="$(mktemp -d "${WORK_PARENT}/piu-infinity-patcher.XXXXXX")"
else
    WORK=""
fi

# ---- Validate Input Image (Strictly Read-Only) ------------------------------
log "Validating input image (read-only): $INPUT"
FILE_BYTES="$(stat -c%s "$INPUT")"
FILE_SECTORS=$((FILE_BYTES / 512))

PART_JSON="$(sfdisk -J "$INPUT" 2>/dev/null)" || die "Failed to read partition table from '$INPUT' via sfdisk."

PART_INFO="$(PART_JSON="$PART_JSON" python3 - "$FILE_SECTORS" << 'PYEOF'
import json, os, re, sys
file_sectors = int(sys.argv[1])
pt = json.loads(os.environ["PART_JSON"]).get("partitiontable", {})
label = pt.get("label", "")
parts = pt.get("partitions", [])
if not parts:
    print("ERROR:No partitions found in image.")
    sys.exit(0)

by_num = {}
for p in parts:
    node = p.get("node", "")
    m = re.search(r'(\d+)$', node)
    if not m:
        continue
    num = int(m.group(1))
    start = int(p.get("start", 0))
    size = int(p.get("size", 0))
    end = start + size - 1
    by_num[num] = (start, size, end)
    if start + size > file_sectors:
        print(f"ERROR:Partition {num} extends past EOF (ends at sector {end}, image has {file_sectors} sectors). This image has a truncated partition past EOF. This patcher targets standard Classic Pump It Up Infinity 1.1 images.")
        sys.exit(0)

for req in (1, 2, 4):
    if req not in by_num:
        print(f"ERROR:Required Classic Infinity partition p{req} is missing (found: {sorted(by_num.keys())}).")
        sys.exit(0)

if by_num[1][0] < 262144:
    print(f"ERROR:Partition 1 starts at sector {by_num[1][0]} (< 262144). Need 128 MiB gap before p1 for BIOS boot + EFI System partitions.")
    sys.exit(0)

if label == "gpt" and (5 in by_num or 6 in by_num):
    print("ERROR:Input image appears to already be GPT-partitioned with p5/p6 (already patched?). Supply an original MBR Classic Infinity 1.1 image.")
    sys.exit(0)

print(f"OK {label} {by_num[1][0]} {by_num[1][1]} {by_num[2][0]} {by_num[2][1]} {by_num[4][0]} {by_num[4][1]}")
PYEOF
)"

if [[ "$PART_INFO" == ERROR:* ]]; then
    die "${PART_INFO#ERROR:}"
fi

read -r _ PT_LABEL P1_START P1_SECTORS P2_START P2_SECTORS P4_START P4_SECTORS <<< "$PART_INFO"
P1_BYTES=$((P1_SECTORS * 512))
ok "Partition table '$PT_LABEL' valid: p1(sys)=${P1_SECTORS}s@${P1_START}, p2(game)=${P2_SECTORS}s@${P2_START}, p4(stats)=${P4_SECTORS}s@${P4_START}"

# Read partition types and UUIDs read-only
IN_LOOP="$(losetup --find --show --read-only --partscan "$INPUT")"
sleep 0.3
[ -b "${IN_LOOP}p1" ] || die "Kernel did not expose ${IN_LOOP}p1. Ensure loop partition scanning is supported."

P1_TYPE="$(blkid -o value -s TYPE "${IN_LOOP}p1" 2>/dev/null || true)"
P2_TYPE="$(blkid -o value -s TYPE "${IN_LOOP}p2" 2>/dev/null || true)"
P4_TYPE="$(blkid -o value -s TYPE "${IN_LOOP}p4" 2>/dev/null || true)"

SYS_UUID="$(blkid -o value -s UUID "${IN_LOOP}p1" 2>/dev/null || true)"
GAME_UUID="$(blkid -o value -s UUID "${IN_LOOP}p2" 2>/dev/null || true)"
STATS_UUID="$(blkid -o value -s UUID "${IN_LOOP}p4" 2>/dev/null || true)"

losetup -d "$IN_LOOP"
IN_LOOP=""

case "$P1_TYPE" in
    xfs|ext4) ;;
    *) die "Partition p1 (sys) has unexpected filesystem type '${P1_TYPE:-unknown}' (expected xfs or ext4)." ;;
esac
[ -n "$P2_TYPE" ] || die "Partition p2 (game) has no recognizable filesystem signature."
[ -n "$P4_TYPE" ] || die "Partition p4 (stats) has no recognizable filesystem signature."

[ -n "$SYS_UUID" ]   || SYS_UUID="67302e6a-e82b-4f18-8ebe-913052ad979d"
[ -n "$GAME_UUID" ]  || GAME_UUID="f5cc9f3d-950b-49ea-adaa-2026d4d85415"
[ -n "$STATS_UUID" ] || STATS_UUID="7efd4c7b-63be-4850-bc24-2cb2eac2af97"

ok "Detected filesystems & UUIDs:"
printf "       p1 (sys)   : %-6s UUID=%s\n" "$P1_TYPE" "$SYS_UUID"
printf "       p2 (game)  : %-6s UUID=%s\n" "$P2_TYPE" "$GAME_UUID"
printf "       p4 (stats) : %-6s UUID=%s\n" "$P4_TYPE" "$STATS_UUID"

# Check sector 56 presence (without printing proprietary contents)
SEC56_NONZERO="$(python3 - "$INPUT" << 'PYEOF'
import sys
with open(sys.argv[1], "rb") as f:
    f.seek(28672)
    b = f.read(512)
print("YES" if len(b) == 512 and any(b) else "NO")
PYEOF
)"
if [ "$SEC56_NONZERO" = "YES" ]; then
    ok "Sector 56 (offset 28672): present (non-zero, will be extracted to /system/crack/sector56.bin)"
else
    warn "Sector 56 (offset 28672): all zeros! Virtual HDD check will remain inactive unless your image stores it elsewhere."
fi

# Check free disk space
OUT_AVAIL_BYTES=$(($(df -PB1 "$out_dir" | awk 'NR==2{print $4}')))
OUT_NEED_BYTES=$((FILE_BYTES + 536870912)) # input size + 512 MiB
WORK_AVAIL_BYTES=$(($(df -PB1 "$WORK_PARENT" | awk 'NR==2{print $4}')))
WORK_NEED_BYTES=$((P1_BYTES + 2147483648)) # p1 size + 2 GiB

fmt_gib() { python3 -c "print(f'{int($1)/1073741824:.2f} GiB')"; }

if [ "$OUT_AVAIL_BYTES" -lt "$OUT_NEED_BYTES" ]; then
    if [ "$DRY_RUN" -eq 1 ]; then
        warn "Output directory '$out_dir' has $(fmt_gib "$OUT_AVAIL_BYTES") free (needs $(fmt_gib "$OUT_NEED_BYTES"))."
    else
        die "Not enough free space in '$out_dir': $(fmt_gib "$OUT_AVAIL_BYTES") free, need $(fmt_gib "$OUT_NEED_BYTES")."
    fi
else
    ok "Output free space: $(fmt_gib "$OUT_AVAIL_BYTES") (need $(fmt_gib "$OUT_NEED_BYTES"))"
fi

if [ "$WORK_AVAIL_BYTES" -lt "$WORK_NEED_BYTES" ]; then
    if [ "$DRY_RUN" -eq 1 ]; then
        warn "Work directory '$WORK_PARENT' has $(fmt_gib "$WORK_AVAIL_BYTES") free (needs $(fmt_gib "$WORK_NEED_BYTES"))."
    else
        die "Not enough free space in '$WORK_PARENT': $(fmt_gib "$WORK_AVAIL_BYTES") free, need $(fmt_gib "$WORK_NEED_BYTES")."
    fi
else
    ok "Work dir free space ($WORK_PARENT, $WORK_FSTYPE): $(fmt_gib "$WORK_AVAIL_BYTES") (need $(fmt_gib "$WORK_NEED_BYTES"))"
fi

if [ "$DRY_RUN" -eq 1 ]; then
    cat << EOF

=== DRY RUN COMPLETE ===
  Input  : $INPUT ($(fmt_gib "$FILE_BYTES"))
  Output : $OUTPUT
  GPU    : $GPU_MODE $([ "$GPU_MODE" != "mesa" ] && echo "(NVIDIA $NVIDIA_VER)")
  Plan   :
    1. Build Debian 12 (bookworm) amd64+i386 sys.img (Linux 6.1, XFS v4 support)
    2. Install GPU driver profile: $GPU_MODE
    3. Compile uname_hook.so (runtime sector56.bin) + piuio_kbd_hook.so (1000 Hz evdev)
    4. Write game.sh (ALSA dmix@48kHz, xrandr 640x480@60), startup.sh, fstab (USB sda..sdj)
    5. Extract /system/crack/*, boot assets & 32-bit legacy libs from input p1 (direct or QEMU)
    6. Sparse-copy input -> output, convert MBR->GPT, add BIOS boot (p5) + EFI (p6)
    7. Write sys.img -> p1 and install dual Legacy BIOS + UEFI standalone GRUB2
EOF
    exit 0
fi

# ---- Step 1: Extract sector 56 ----------------------------------------------
log "Extracting sector 56 (512 bytes at offset 28672)..."
dd if="$INPUT" of="${WORK}/sector56.bin" bs=512 skip=56 count=1 status=none
[ "$(stat -c%s "${WORK}/sector56.bin")" -eq 512 ] || die "Failed to extract 512-byte sector 56."

# ---- Step 2: Create Debian 12 sys.img via debootstrap -----------------------
log "Creating Debian 12 (bookworm) ext4 system image ($(fmt_gib "$P1_BYTES"))..."
SYS_IMG="${WORK}/sys.img"
truncate -s "$P1_BYTES" "$SYS_IMG"
mkfs.ext4 -q -F -L sys -U "$SYS_UUID" "$SYS_IMG"

SYS_MNT="${WORK}/root"
mkdir -p "$SYS_MNT"
mount "$SYS_IMG" "$SYS_MNT"

log "Running debootstrap (Debian 12 bookworm amd64)..."
debootstrap --arch=amd64 bookworm "$SYS_MNT" http://deb.debian.org/debian

cat << 'EOF' > "${SYS_MNT}/etc/apt/sources.list"
deb http://deb.debian.org/debian bookworm main contrib non-free non-free-firmware
deb http://deb.debian.org/debian bookworm-updates main contrib non-free non-free-firmware
deb http://security.debian.org/debian-security bookworm-security main contrib non-free non-free-firmware
EOF

mount --bind /dev "${SYS_MNT}/dev"
mount --bind /dev/pts "${SYS_MNT}/dev/pts"
mount -t proc proc "${SYS_MNT}/proc"
mount -t sysfs sysfs "${SYS_MNT}/sys"
CHROOT_BOUND_DIR="$SYS_MNT"
cp -L /etc/resolv.conf "${SYS_MNT}/etc/resolv.conf"

log "Installing Linux 6.1 kernel, core packages, Xorg, ALSA, and 32-bit runtime..."
chroot "$SYS_MNT" /usr/bin/env DEBIAN_FRONTEND=noninteractive bash -euo pipefail -c '
dpkg --add-architecture i386
apt-get update
apt-get install -y --no-install-recommends linux-image-amd64 linux-headers-amd64
apt-get install -y --no-install-recommends \
    grub-efi-amd64-bin grub-pc-bin grub2-common efibootmgr \
    systemd-sysv udev kmod initramfs-tools dbus locales sudo \
    openssh-server network-manager xfsprogs usbutils pciutils psmisc procps kbd \
    firmware-linux-free firmware-misc-nonfree firmware-realtek firmware-intel-sound firmware-sof-signed \
    alsa-utils xserver-xorg-core xserver-xorg-input-libinput xserver-xorg-input-evdev \
    xinit x11-xserver-utils x11-utils xloadimage \
    build-essential pkg-config libglvnd-dev
apt-get install -y --no-install-recommends \
    libc6:i386 libstdc++6:i386 libgcc-s1:i386 zlib1g:i386 libbz2-1.0:i386 \
    libx11-6:i386 libxext6:i386 libxrandr2:i386 libxtst6:i386 libxi6:i386 \
    libxmu6:i386 libxrender1:i386 libgl1:i386 libglu1-mesa:i386 libglvnd0:i386 \
    libvorbisfile3:i386 libvorbis0a:i386 libogg0:i386 libmad0:i386 \
    libjpeg62-turbo:i386 libgpg-error0:i386 libpulse0:i386 \
    libasound2:i386 libasound2-plugins:i386 libusb-0.1-4:i386 \
    gcc-multilib libusb-dev:i386 linux-libc-dev:i386

sed -i "s/^# *en_US.UTF-8 UTF-8/en_US.UTF-8 UTF-8/" /etc/locale.gen
locale-gen
echo "LANG=en_US.UTF-8" > /etc/default/locale
echo "infinity" > /etc/hostname
cat << HE > /etc/hosts
127.0.0.1 localhost
127.0.1.1 infinity
HE

echo "root:piu" | chpasswd
if ! id -u piu >/dev/null 2>&1; then
    useradd -m -s /bin/bash -G audio,video,input,plugdev piu
fi
echo "piu:piu" | chpasswd
echo "piu ALL=(ALL) NOPASSWD: ALL" > /etc/sudoers.d/piu
chmod 440 /etc/sudoers.d/piu
'

KVER="$(ls "${SYS_MNT}/lib/modules" | sort -V | tail -n1)"
[ -n "$KVER" ] || die "Could not detect installed Linux kernel version in /lib/modules."
ok "Installed kernel version: $KVER"

# ---- Step 3: Install Selected GPU Driver Profile ----------------------------
mkdir -p "${SYS_MNT}/system/crack" "${SYS_MNT}/system/legacy-libs" \
         "${SYS_MNT}/game" "${SYS_MNT}/stats" "${SYS_MNT}/infinity" "${SYS_MNT}/temp"
ln -sfn /game/infinity/ "${SYS_MNT}/infinity/infinity"

if [ "$GPU_MODE" = "nvidia-open" ] || [ "$GPU_MODE" = "nvidia-legacy" ]; then
    NV_MOD_TYPE="open"
    [ "$GPU_MODE" = "nvidia-legacy" ] && NV_MOD_TYPE="proprietary"

    if [ -n "$NVIDIA_RUN" ]; then
        NV_RUN_SRC="$NVIDIA_RUN"
        log "Using local NVIDIA installer: $NV_RUN_SRC"
    else
        NV_CACHE_DIR="/var/cache/piu-infinity-patcher"
        mkdir -p "$NV_CACHE_DIR"
        NV_RUN_SRC="${NV_CACHE_DIR}/NVIDIA-Linux-x86_64-${NVIDIA_VER}.run"
        if [ ! -s "$NV_RUN_SRC" ]; then
            NV_URL="https://us.download.nvidia.com/XFree86/Linux-x86_64/${NVIDIA_VER}/NVIDIA-Linux-x86_64-${NVIDIA_VER}.run"
            log "Downloading NVIDIA driver ${NVIDIA_VER}..."
            curl -fL --retry 3 -o "${NV_RUN_SRC}.part" "$NV_URL"
            mv "${NV_RUN_SRC}.part" "$NV_RUN_SRC"
        else
            ok "Using cached NVIDIA installer: $NV_RUN_SRC"
        fi
    fi

    log "Installing NVIDIA ${NVIDIA_VER} (--kernel-module-type=${NV_MOD_TYPE}) + 32-bit GLX..."
    cp "$NV_RUN_SRC" "${SYS_MNT}/tmp/nvidia.run"
    chmod +x "${SYS_MNT}/tmp/nvidia.run"

    chroot "$SYS_MNT" /usr/bin/env KVER="$KVER" NV_MOD_TYPE="$NV_MOD_TYPE" bash -euo pipefail -c '
/tmp/nvidia.run --extract-only --target /tmp/nv_extract
/tmp/nv_extract/nvidia-installer \
    --silent \
    --accept-license \
    --no-questions \
    --no-x-check \
    --no-nouveau-check \
    --no-rpms \
    --no-dkms \
    --kernel-name="${KVER}" \
    --kernel-source-path="/lib/modules/${KVER}/source" \
    --kernel-output-path="/lib/modules/${KVER}/build" \
    --kernel-module-type="${NV_MOD_TYPE}" \
    --install-compat32-libs \
    --compat32-libdir=/usr/lib/i386-linux-gnu \
    --x-prefix=/usr \
    --x-module-path=/usr/lib/xorg/modules \
    --no-backup \
    --log-file-name=/var/log/nvidia-installer.log
rm -rf /tmp/nvidia.run /tmp/nv_extract
'

    cat << 'EOF' > "${SYS_MNT}/etc/modprobe.d/nvidia-piu.conf"
blacklist nouveau
options nouveau modeset=0
options nvidia-drm modeset=1 fbdev=1
options nvidia NVreg_PreserveVideoMemoryAllocations=1
EOF

    cat << 'EOF' > "${SYS_MNT}/system/xorg.conf"
Section "ServerLayout"
    Identifier     "Default Layout"
    Screen         "Default Screen" 0 0
EndSection

Section "ServerFlags"
    Option         "DontZap" "true"
    Option         "DontZoom" "true"
    Option         "BlankTime" "0"
    Option         "StandbyTime" "0"
    Option         "SuspendTime" "0"
    Option         "OffTime" "0"
EndSection

Section "Monitor"
    Identifier     "Default Monitor"
    Option         "DPMS" "false"
EndSection

Section "Device"
    Identifier     "NVIDIA_GPU"
    Driver         "nvidia"
    Option         "AllowEmptyInitialConfiguration" "TRUE"
    Option         "TripleBuffer" "FALSE"
    Option         "RegistryDwords" "PowerMizerEnable=0x1; PerfLevelSrc=0x2222; PowerMizerDefault=0x1; PowerMizerDefaultAC=0x1"
EndSection

Section "Screen"
    Identifier     "Default Screen"
    Device         "NVIDIA_GPU"
    Monitor        "Default Monitor"
    DefaultDepth    24
    Option         "ConnectToAcpid" "FALSE"
    SubSection     "Display"
        Depth       24
    EndSubSection
EndSection
EOF

    GRUB_CMDLINE="quiet nvidia-drm.modeset=1 nouveau.modeset=0 usbcore.autosuspend=-1"
else
    log "Installing AMD / Intel Mesa (64-bit + 32-bit DRI/GLX/Vulkan)..."
    chroot "$SYS_MNT" /usr/bin/env DEBIAN_FRONTEND=noninteractive bash -euo pipefail -c '
apt-get install -y --no-install-recommends \
    xserver-xorg-video-amdgpu xserver-xorg-video-intel \
    xserver-xorg-video-vesa xserver-xorg-video-fbdev \
    firmware-amd-graphics \
    libgl1-mesa-dri:amd64 libgl1-mesa-dri:i386 \
    libglx-mesa0:amd64 libglx-mesa0:i386 \
    mesa-vulkan-drivers:amd64 mesa-vulkan-drivers:i386
'

    cat << 'EOF' > "${SYS_MNT}/system/xorg.conf"
Section "ServerFlags"
    Option         "DontZap" "true"
    Option         "DontZoom" "true"
    Option         "BlankTime" "0"
    Option         "StandbyTime" "0"
    Option         "SuspendTime" "0"
    Option         "OffTime" "0"
EndSection

Section "Monitor"
    Identifier     "Default Monitor"
    Option         "DPMS" "false"
EndSection
EOF

    GRUB_CMDLINE="quiet usbcore.autosuspend=-1"
fi

# ---- Step 4: Compile Hooks & Write System Configs/Scripts -------------------
log "Compiling 32-bit hooks (uname_hook.so + piuio_kbd_hook.so)..."
cp "${HOOKS_DIR}/uname_hook.c" "${SYS_MNT}/system/crack/uname_hook.c"
cp "${HOOKS_DIR}/piuio_kbd_hook.c" "${SYS_MNT}/system/crack/piuio_kbd_hook.c"
cp "${WORK}/sector56.bin" "${SYS_MNT}/system/crack/sector56.bin"
chmod 644 "${SYS_MNT}/system/crack/sector56.bin"

chroot "$SYS_MNT" bash -euo pipefail -c '
gcc -m32 -O2 -Wall -Wextra -shared -fPIC /system/crack/uname_hook.c -o /system/crack/uname_hook.so -ldl -lpthread
gcc -m32 -O2 -Wall -Wextra -shared -fPIC /system/crack/piuio_kbd_hook.c -o /system/crack/piuio_kbd_hook.so -ldl -lpthread
chmod 755 /system/crack/uname_hook.so /system/crack/piuio_kbd_hook.so
'
ok "Compiled uname_hook.so and piuio_kbd_hook.so."

echo "/system/legacy-libs" > "${SYS_MNT}/etc/ld.so.conf.d/piu-legacy.conf"

cat << 'EOF' > "${SYS_MNT}/etc/modules-load.d/piu-usb.conf"
usb-storage
uas
vfat
nls_cp437
nls_iso8859-1
EOF

# USB profile mount points (/dev/sda..sdj supports both SATA and NVMe-only PCs)
for ltr in a b c d e f g h i j; do
    mkdir -p "${SYS_MNT}/mnt/sd${ltr}"
done

cat << EOF > "${SYS_MNT}/etc/fstab"
# <file system>                               <mount point> <type> <options>                    <dump> <pass>
UUID=${SYS_UUID}                              /             ext4   rw,noatime,errors=remount-ro 0      1
LABEL=EFI                                     /boot/efi     vfat   umask=0077,nofail            0      2
UUID=${GAME_UUID}                             /game         ${P2_TYPE} ro,noatime               0      0
UUID=${STATS_UUID}                            /stats        ${P4_TYPE} rw,defaults              0      0
LABEL=swap                                    none          swap   sw,nofail                    0      0
tmpfs                                         /tmp          tmpfs  rw,nosuid,nodev              0      0

# USB Memory Card profiles (StepMania MemoryCardDriverThreaded_Linux)
EOF
for ltr in a b c d e f g h i j; do
    printf '/dev/sd%-9s /mnt/sd%-7s vfat    defaults,noauto,noexec,noatime  0 0\n' "$ltr" "$ltr" >> "${SYS_MNT}/etc/fstab"
    printf '/dev/sd%-9s /mnt/sd%-7s vfat    defaults,noauto,noexec,noatime  0 0\n' "${ltr}1" "$ltr" >> "${SYS_MNT}/etc/fstab"
done

# /system/startup.sh
if [ "$GPU_MODE" = "mesa" ]; then
    GPU_MODPROBE="modprobe evdev 2>/dev/null || true"
    GPU_ENV_BLOCK='export vblank_mode=1'
else
    GPU_MODPROBE='modprobe nvidia nvidia_modeset nvidia_drm nvidia_uvm 2>/dev/null || true
modprobe evdev 2>/dev/null || true'
    GPU_ENV_BLOCK='export __GL_SYNC_TO_VBLANK=1
export __GL_MaxFramesAllowed=1
export __GL_THREADED_OPTIMIZATIONS=0
export __GL_YIELD="USLEEP"
export __GL_GSYNC_ALLOWED=0
export __GL_VRR_ALLOWED=0
if [ -e /dev/nvidia0 ]; then
    export __GLX_VENDOR_LIBRARY_NAME=nvidia
fi'
fi

cat << EOF > "${SYS_MNT}/system/startup.sh"
#!/bin/bash

if [ ! -e /run/piu_vt_init ]; then
    touch /run/piu_vt_init 2>/dev/null || true
    chvt 2 2>/dev/null || true
fi
sleep 1

# For microdog emulator
mkdir -p /var/run/microdog

# Set CPU frequency scaling governor to performance (eliminates P/E-core jitter)
for gov in /sys/devices/system/cpu/cpu*/cpufreq/scaling_governor; do
    [ -w "\$gov" ] && echo performance > "\$gov" 2>/dev/null || true
done

# Legacy USB 2.0 workaround (non-fatal; never touch xhci_hcd)
rmmod ehci_hcd 2>/dev/null || true

# Preserve legacy hardware marker
rm -f /stats/MK*
touch /stats/MK9 2>/dev/null || true

# Ensure GPU and input kernel modules are loaded
${GPU_MODPROBE}

# Launch Xorg + Pump It Up Infinity
exec xinit /system/game.sh -- :0 vt2 -nolisten tcp -config /system/xorg.conf > /var/log/xoutput.log 2> /var/log/xoutputerror.log
EOF
chmod 755 "${SYS_MNT}/system/startup.sh"

# /system/game.sh
cat << EOF > "${SYS_MNT}/system/game.sh"
#!/bin/bash

# Low-latency graphics tuning (${GPU_MODE})
${GPU_ENV_BLOCK}

# Legacy 32-bit shared libs (libpng12.so.0, libgcrypt.so.11, libGLEW.so.1.5)
export LD_LIBRARY_PATH="/system/legacy-libs\${LD_LIBRARY_PATH:+:\$LD_LIBRARY_PATH}"

# Display setup: prefer primary connected output, else first DP-* output, else first connected output
export DISPLAY=":0"
PRIM=\$(xrandr --query 2>/dev/null | awk '/ connected primary/{print \$1; exit}')
if [ -z "\$PRIM" ]; then
    PRIM=\$(xrandr --query 2>/dev/null | awk '/^DP-[0-9]+ connected/{print \$1; exit}')
fi
if [ -z "\$PRIM" ]; then
    PRIM=\$(xrandr --query 2>/dev/null | awk '/ connected/{print \$1; exit}')
fi
if [ -n "\$PRIM" ]; then
    for out in \$(xrandr --query 2>/dev/null | awk '/ connected/{print \$1}'); do
        [ "\$out" != "\$PRIM" ] && xrandr --output "\$out" --off 2>/dev/null || true
    done
    if ! xrandr --output "\$PRIM" --primary --mode 640x480 --rate 60 2>/dev/null; then
        if ! xrandr --output "\$PRIM" --primary --mode 640x480 2>/dev/null; then
            MODE60=\$(xrandr --query 2>/dev/null | awk -v c="\$PRIM" '
                \$1==c {in_c=1; next}
                in_c && /^[^ ]/ {in_c=0}
                in_c && /60\\.00/ {print \$1; exit}
            ')
            [ -n "\$MODE60" ] && xrandr --output "\$PRIM" --primary --mode "\$MODE60" --rate 60 2>/dev/null || true
        fi
    fi
fi

xset s off 2>/dev/null || true
xset -dpms 2>/dev/null || true
xset s noblank 2>/dev/null || true
xset r off 2>/dev/null || true
[ -f /system/boot.png ] && xsetbg -border '#000000' -fullscreen -center /system/boot.png 2>/dev/null || true
[ -f /system/none.xbm ] && xsetroot -cursor /system/none.xbm /system/none.xbm 2>/dev/null || true

# Unmute ALL playback controls across ALL ALSA cards
for card_dir in /proc/asound/card[0-9]*; do
    [ -d "\$card_dir" ] || continue
    c=\$(basename "\$card_dir" | sed 's/card//')
    amixer -c "\$c" -q sset 'Auto-Mute Mode' Disabled 2>/dev/null || true
    while IFS= read -r ctl; do
        [ -n "\$ctl" ] || continue
        case "\$ctl" in
            *Mic*|*Capture*|*Beep*|*Loopback*|*Input*|*Auto-Mute*) continue ;;
        esac
        if amixer -c "\$c" sget "\$ctl" 2>/dev/null | grep -qiE "Playback|pvolume|pswitch"; then
            amixer -c "\$c" -q sset "\$ctl" 95% unmute 2>/dev/null || true
            amixer -c "\$c" -q sset "\$ctl" unmute 2>/dev/null || true
        fi
    done < <(amixer -c "\$c" scontrols 2>/dev/null | sed -n "s/^Simple mixer control '\\([^']*\\)'.*/\\1/p")
done

# Auto-configure ALSA routing for pump (redirects hw:0,0 & default -> plug -> dmix@48kHz)
# Priority: 1) Any USB audio headset/DAC, 2) Onboard analog (PCH/Intel/Generic/ALC/SB),
#           3) Any non-NVIDIA/non-HDMI card, 4) card 0 fallback
write_asound_conf() {
    local card_id="\$1"
    local mode="\$2"
    if [ "\$mode" = "tuned" ]; then
        cat << ASOUND_EOF > /etc/asound.conf
pcm.piu_real_hw {
    type hw
    card "\${card_id}"
    device 0
}
pcm.piu_dmix {
    type dmix
    ipc_key 40601
    ipc_perm 0666
    slave {
        pcm "piu_real_hw"
        channels 2
        rate 48000
        period_time 5000
        buffer_time 20000
    }
}
pcm.!default {
    type plug
    slave.pcm "piu_dmix"
}
pcm.!hw {
    @args [ CARD DEV SUBDEV ]
    @args.CARD {
        type string
        default "\${card_id}"
    }
    @args.DEV {
        type integer
        default 0
    }
    @args.SUBDEV {
        type integer
        default -1
    }
    type plug
    slave.pcm "piu_dmix"
}
ctl.!default {
    type hw
    card "\${card_id}"
}
ASOUND_EOF
    else
        cat << ASOUND_EOF > /etc/asound.conf
pcm.piu_real_hw {
    type hw
    card "\${card_id}"
    device 0
}
pcm.piu_dmix {
    type dmix
    ipc_key 40601
    ipc_perm 0666
    slave {
        pcm "piu_real_hw"
        channels 2
        rate 48000
    }
}
pcm.!default {
    type plug
    slave.pcm "piu_dmix"
}
pcm.!hw {
    @args [ CARD DEV SUBDEV ]
    @args.CARD {
        type string
        default "\${card_id}"
    }
    @args.DEV {
        type integer
        default 0
    }
    @args.SUBDEV {
        type integer
        default -1
    }
    type plug
    slave.pcm "piu_dmix"
}
ctl.!default {
    type hw
    card "\${card_id}"
}
ASOUND_EOF
    fi
}

setup_piu_audio() {
    local log="/var/log/pump_audio.log"
    {
        echo "=== \$(date -Iseconds) ==="
        echo "--- /proc/asound/cards ---"
        cat /proc/asound/cards 2>/dev/null || echo "(no cards)"
    } > "\$log"

    local -a candidates=()
    local cdir cnum id

    # 1) Any USB audio headset / DAC
    for cdir in /proc/asound/card[0-9]*; do
        [ -d "\$cdir" ] || continue
        [ -f "\${cdir}/usbid" ] || continue
        cnum=\$(basename "\$cdir" | sed 's/card//')
        id=\$(grep -E "^ *\${cnum} \\[" /proc/asound/cards 2>/dev/null | sed -n 's/^ *[0-9][0-9]* \\[\\([^] ]*\\).*/\\1/p')
        [ -n "\$id" ] && candidates+=("\$id")
    done

    # 2) Onboard motherboard analog (Intel PCH, AMD Generic, SB, ALC)
    while IFS= read -r id; do
        [ -n "\$id" ] && candidates+=("\$id")
    done < <(grep -iE '^ *[0-9]+ \\[(PCH|Generic|Intel|SB|ALC)' /proc/asound/cards 2>/dev/null | sed -n 's/^ *[0-9][0-9]* \\[\\([^] ]*\\).*/\\1/p')

    # 3) First remaining non-NVIDIA / non-HDMI card(s)
    while IFS= read -r id; do
        [ -n "\$id" ] && candidates+=("\$id")
    done < <(grep -E '^ *[0-9]+ \\[' /proc/asound/cards 2>/dev/null | grep -ivE 'NVidia|HDMI' | sed -n 's/^ *[0-9][0-9]* \\[\\([^] ]*\\).*/\\1/p')

    # 4) Final fallback: card 0
    candidates+=("0")

    local seen=" "
    local selected=""
    for cid in "\${candidates[@]}"; do
        case "\$seen" in
            *" \$cid "*) continue ;;
        esac
        seen="\${seen}\${cid} "
        for mode in tuned relaxed; do
            write_asound_conf "\$cid" "\$mode"
            if dd if=/dev/zero bs=8820 count=1 status=none | timeout 2 aplay -D hw:0,0 -f S16_LE -c 2 -r 44100 -q 2>> "\$log"; then
                selected="\$cid"
                echo "SELECTED card=\${cid} mode=\${mode} (aplay rc=0)" >> "\$log"
                break 2
            else
                echo "FAILED card=\${cid} mode=\${mode} (aplay rc=\$?)" >> "\$log"
            fi
        done
    done

    if [ -z "\$selected" ]; then
        echo "WARNING: no ALSA candidate passed self-test; leaving last /etc/asound.conf" >> "\$log"
    fi
}

setup_piu_audio

# Reset to known state
killall -9 usbdaemon 2>/dev/null || true
killall -9 pump 2>/dev/null || true
killall -9 microdog_emu 2>/dev/null || true

cd /system/crack/

# Pump binary deletes itself after startup, restore from backup
if [ -f pump.bak ]; then
    cp -f pump.bak pump
    chmod 755 pump
fi

# Start dongle emulator and wait for socket
./microdog_emu infinity.key > /var/log/microdog.log 2>&1 &
for _ in 1 2 3 4 5 6 7 8 9 10; do
    [ -S /var/run/microdog/u.daemon ] && break
    sleep 0.2
done

# Preload uname_hook.so + I/O hook selection:
# 1. Real PIUIO board (0547:1002) -> native driver
# 2. LXIO board (0d2f) -> piuio_hook.so
# 3. Keyboard -> piuio_kbd_hook.so (1000 Hz evdev + inotify)
PRELOAD_LIBS="/system/crack/uname_hook.so"
if lsusb -d 0547:1002 >/dev/null 2>&1; then
    echo "IO_MODE=piuio" > /var/log/pump_io.log
elif lsusb 2>/dev/null | grep -iq 0d2f && [ -f /system/crack/piuio_hook.so ]; then
    PRELOAD_LIBS="\${PRELOAD_LIBS}:/system/crack/piuio_hook.so"
    echo "IO_MODE=piuio_hook" > /var/log/pump_io.log
else
    PRELOAD_LIBS="\${PRELOAD_LIBS}:/system/crack/piuio_kbd_hook.so"
    echo "IO_MODE=piuio_kbd_hook" > /var/log/pump_io.log
fi

env LD_PRELOAD="\$PRELOAD_LIBS" ./pump > /var/log/pump_stdout.log 2> /var/log/pump_stderr.log
PUMP_RC=\$?
echo "PUMP_EXIT_RC=\$PUMP_RC" > /var/log/pump_exit.log
exit \$PUMP_RC
EOF
chmod 755 "${SYS_MNT}/system/game.sh"

# systemd autostart service
cat << EOF > "${SYS_MNT}/etc/systemd/system/piu-infinity.service"
[Unit]
Description=Pump It Up Infinity (${GPU_MODE} Modernized)
After=local-fs.target systemd-udev-settle.service sound.target
Wants=local-fs.target
StartLimitIntervalSec=60
StartLimitBurst=3

[Service]
Type=simple
ExecStart=/system/startup.sh
Restart=always
RestartSec=3
StandardInput=null
StandardOutput=journal
StandardError=journal

[Install]
WantedBy=multi-user.target
EOF
ln -sfn /etc/systemd/system/piu-infinity.service "${SYS_MNT}/etc/systemd/system/multi-user.target.wants/piu-infinity.service"

cat << EOF > "${SYS_MNT}/etc/default/grub"
GRUB_DEFAULT=0
GRUB_TIMEOUT=3
GRUB_DISTRIBUTOR="Pump It Up Infinity"
GRUB_CMDLINE_LINUX_DEFAULT="${GRUB_CMDLINE}"
GRUB_CMDLINE_LINUX=""
GRUB_DISABLE_OS_PROBER=true
EOF

# Rebuild initramfs & clean apt cache
chroot "$SYS_MNT" bash -euo pipefail -c '
apt-get clean
update-initramfs -u -k all
ldconfig
'

# Cleanly unbind chroot before extraction
unbind_chroot "$SYS_MNT"

# ---- Step 5: Extract Original Game Assets & Legacy Libs from Input p1 -------
log "Extracting original game files & legacy 32-bit libs from input p1..."

extract_from_mounted_orig() {
    local orig="$1"
    local dst="$2"

    # Copy /system/crack/* while preserving our newly compiled hooks & sector56.bin
    if [ -d "${orig}/system/crack" ]; then
        for f in "${orig}/system/crack/"*; do
            [ -e "$f" ] || continue
            local bn
            bn="$(basename "$f")"
            case "$bn" in
                uname_hook.c|uname_hook.so|piuio_kbd_hook.c|piuio_kbd_hook.so|sector56.bin) continue ;;
            esac
            cp -a "$f" "${dst}/system/crack/"
        done
    fi

    # Ensure both pump and pump.bak exist
    if [ -f "${dst}/system/crack/pump.bak" ] && [ ! -f "${dst}/system/crack/pump" ]; then
        cp -a "${dst}/system/crack/pump.bak" "${dst}/system/crack/pump"
    elif [ -f "${dst}/system/crack/pump" ] && [ ! -f "${dst}/system/crack/pump.bak" ]; then
        cp -a "${dst}/system/crack/pump" "${dst}/system/crack/pump.bak"
    fi
    chmod 755 "${dst}/system/crack/pump" "${dst}/system/crack/pump.bak" 2>/dev/null || true

    # Copy boot/helper assets
    for name in boot.png none.xbm poweroff clean.sh; do
        if [ -f "${orig}/system/${name}" ]; then
            cp -a "${orig}/system/${name}" "${dst}/system/${name}"
        fi
    done
    chmod 755 "${dst}/system/poweroff" "${dst}/system/clean.sh" 2>/dev/null || true

    # Copy legacy 32-bit shared libraries (dereferencing symlinks)
    for lib in libpng12.so.0 libgcrypt.so.11 libGLEW.so.1.5; do
        local found=""
        for cand in \
            "${orig}/system/legacy-libs/${lib}" \
            "${orig}/lib/i386-linux-gnu/${lib}" \
            "${orig}/usr/lib/i386-linux-gnu/${lib}" \
            "${orig}/lib/${lib}" \
            "${orig}/usr/lib/${lib}"; do
            if [ -e "$cand" ]; then
                found="$cand"
                break
            fi
        done
        if [ -z "$found" ]; then
            found="$(find "${orig}/lib" "${orig}/usr/lib" -name "${lib}*" 2>/dev/null | head -n1 || true)"
        fi
        if [ -n "$found" ]; then
            cp -L "$found" "${dst}/system/legacy-libs/${lib}"
            chmod 755 "${dst}/system/legacy-libs/${lib}"
        else
            echo "MISSING_LIB:${lib}" >&2
            return 1
        fi
    done
}

EXTRACTED_DIRECT=0
IN_LOOP="$(losetup --find --show --read-only --partscan "$INPUT")"
sleep 0.3
ORIG_MNT="${WORK}/orig_p1"
mkdir -p "$ORIG_MNT"
if mount -o ro,norecovery "${IN_LOOP}p1" "$ORIG_MNT" 2>/dev/null; then
    log "Host kernel mounted input p1 directly — copying assets..."
    extract_from_mounted_orig "$ORIG_MNT" "$SYS_MNT"
    umount "$ORIG_MNT"
    chroot "$SYS_MNT" ldconfig
    EXTRACTED_DIRECT=1
fi
losetup -d "$IN_LOOP"
IN_LOOP=""

if [ "$EXTRACTED_DIRECT" -eq 0 ]; then
    log "Host kernel cannot mount XFS v4 directly — using automatic QEMU extraction fallback..."
    cp "${SYS_MNT}/boot/vmlinuz-${KVER}" "${WORK}/vmlinuz"
    cp "${SYS_MNT}/boot/initrd.img-${KVER}" "${WORK}/initrd"
    sync
    umount "$SYS_MNT"

    python3 - "${WORK}/vmlinuz" "${WORK}/initrd" "$SYS_IMG" "$INPUT" << 'PYEOF'
import os, select, subprocess, sys, time

vmlinuz, initrd, sys_img, orig_img = sys.argv[1:5]
cmd = [
    "qemu-system-x86_64",
    "-M", "pc", "-m", "1024", "-smp", "2",
    "-nographic", "-serial", "stdio", "-monitor", "none",
    "-kernel", vmlinuz,
    "-initrd", initrd,
    "-append", "root=/dev/sda rw console=ttyS0 init=/bin/bash quiet",
    "-drive", f"file={sys_img},format=raw,if=ide",
    "-drive", f"file={orig_img},format=raw,if=virtio,readonly=on",
]

guest_script = r'''
stty -echo 2>/dev/null || true
export PATH=/usr/sbin:/usr/bin:/sbin:/bin
mount -t proc proc /proc 2>/dev/null || true
mount -t sysfs sysfs /sys 2>/dev/null || true
mount -t devtmpfs devtmpfs /dev 2>/dev/null || true
mount -o remount,rw /
modprobe xfs 2>/dev/null || true
mkdir -p /mnt/orig
if ! mount -o ro,norecovery /dev/vda1 /mnt/orig; then
    echo "EXTRACT""_FAIL:mount_vda1"
    poweroff -f
fi

for f in /mnt/orig/system/crack/*; do
    [ -e "$f" ] || continue
    bn=$(basename "$f")
    case "$bn" in
        uname_hook.c|uname_hook.so|piuio_kbd_hook.c|piuio_kbd_hook.so|sector56.bin) continue ;;
    esac
    cp -a "$f" /system/crack/
done

if [ -f /system/crack/pump.bak ] && [ ! -f /system/crack/pump ]; then
    cp -a /system/crack/pump.bak /system/crack/pump
elif [ -f /system/crack/pump ] && [ ! -f /system/crack/pump.bak ]; then
    cp -a /system/crack/pump /system/crack/pump.bak
fi
chmod 755 /system/crack/pump /system/crack/pump.bak 2>/dev/null || true

for name in boot.png none.xbm poweroff clean.sh; do
    [ -f "/mnt/orig/system/${name}" ] && cp -a "/mnt/orig/system/${name}" "/system/${name}"
done
chmod 755 /system/poweroff /system/clean.sh 2>/dev/null || true

missing=0
for lib in libpng12.so.0 libgcrypt.so.11 libGLEW.so.1.5; do
    found=""
    for cand in \
        "/mnt/orig/system/legacy-libs/${lib}" \
        "/mnt/orig/lib/i386-linux-gnu/${lib}" \
        "/mnt/orig/usr/lib/i386-linux-gnu/${lib}" \
        "/mnt/orig/lib/${lib}" \
        "/mnt/orig/usr/lib/${lib}"; do
        if [ -e "$cand" ]; then
            found="$cand"
            break
        fi
    done
    if [ -z "$found" ]; then
        found=$(find /mnt/orig/lib /mnt/orig/usr/lib -name "${lib}*" 2>/dev/null | head -n1 || true)
    fi
    if [ -n "$found" ]; then
        cp -L "$found" "/system/legacy-libs/${lib}"
        chmod 755 "/system/legacy-libs/${lib}"
    else
        echo "MISSING_LIB=${lib}"
        missing=1
    fi
done

ldconfig 2>/dev/null || true
umount /mnt/orig 2>/dev/null || true
rmdir /mnt/orig 2>/dev/null || true

for req in /system/crack/pump /system/crack/pump.bak /system/crack/microdog_emu /system/crack/infinity.key \
           /system/legacy-libs/libpng12.so.0 /system/legacy-libs/libgcrypt.so.11 /system/legacy-libs/libGLEW.so.1.5; do
    if [ ! -f "$req" ]; then
        echo "MISSING_REQ=${req}"
        missing=1
    fi
done

sync
mount -o remount,ro / 2>/dev/null || true
if [ "$missing" -eq 0 ]; then
    echo "EXTRACT""_OK"
else
    echo "EXTRACT""_FAIL:missing_files"
fi
poweroff -f
'''

proc = subprocess.Popen(cmd, stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, bufsize=0)
buf = b""
sent = False
t0 = time.time()
result = None

while time.time() - t0 < 120:
    r, _, _ = select.select([proc.stdout], [], [], 0.5)
    if r:
        chunk = os.read(proc.stdout.fileno(), 65536)
        if not chunk:
            break
        buf += chunk
        sys.stdout.buffer.write(chunk)
        sys.stdout.buffer.flush()
        if not sent and (b"bash-" in buf or b"# " in buf or b"cannot set terminal" in buf):
            sent = True
            proc.stdin.write(guest_script.encode() + b"\n")
            proc.stdin.flush()
        if b"EXTRACT_OK" in buf:
            result = "OK"
            break
        if b"EXTRACT_FAIL:" in buf:
            result = "FAIL"
            break

if result in ("OK", "FAIL"):
    try:
        proc.wait(timeout=15)
    except Exception:
        proc.terminate()
        try:
            proc.wait(timeout=5)
        except Exception:
            proc.kill()
else:
    proc.terminate()
    try:
        proc.wait(timeout=5)
    except Exception:
        proc.kill()

if result != "OK":
    sys.exit(1)
PYEOF
    [ $? -eq 0 ] || die "QEMU asset extraction from input p1 failed."
else
    sync
    umount "$SYS_MNT"
fi

log "Checking sys.img filesystem integrity..."
e2fsck_rc=0
e2fsck -f -y "$SYS_IMG" >/dev/null || e2fsck_rc=$?
[ "$e2fsck_rc" -le 1 ] || die "e2fsck reported an error (rc=${e2fsck_rc}) on built sys.img."

# Verify key extracted artifacts exist inside sys.img via debugfs
for req in \
    /system/crack/pump \
    /system/crack/pump.bak \
    /system/crack/microdog_emu \
    /system/crack/infinity.key \
    /system/crack/sector56.bin \
    /system/crack/uname_hook.so \
    /system/crack/piuio_kbd_hook.so \
    /system/legacy-libs/libpng12.so.0 \
    /system/legacy-libs/libgcrypt.so.11 \
    /system/legacy-libs/libGLEW.so.1.5; do
    debugfs -R "stat $req" "$SYS_IMG" 2>/dev/null | grep -q "^Inode:" || die "Missing expected file in sys.img: $req"
done
ok "Verified all game binaries, hooks, sector56.bin, and 32-bit legacy libraries."

# ---- Step 6: Assemble Standalone Dual-Boot GPT Output Image -----------------
log "Copying input image (sparse-aware) to output: $OUTPUT"
cp --sparse=auto "$INPUT" "$OUTPUT"

log "Converting MBR to GPT and adding BIOS boot (p5) + EFI System (p6) partitions..."
sgdisk -g "$OUTPUT" >/dev/null
sgdisk -n 5:2048:4095 -t 5:ef02 -c 5:"BIOS boot" "$OUTPUT" >/dev/null
sgdisk -n 6:4096:262143 -t 6:ef00 -c 6:"EFI System" "$OUTPUT" >/dev/null

OUT_LOOP="$(losetup --find --show --partscan "$OUTPUT")"
sleep 0.5
[ -b "${OUT_LOOP}p1" ] || die "Kernel did not expose ${OUT_LOOP}p1."
[ -b "${OUT_LOOP}p6" ] || die "Kernel did not expose ${OUT_LOOP}p6."

log "Writing modernized Debian 12 sys.img to output p1..."
dd if="$SYS_IMG" of="${OUT_LOOP}p1" bs=4M conv=fsync status=progress

log "Formatting EFI System Partition (p6) as FAT32..."
mkfs.vfat -F 32 -n EFI "${OUT_LOOP}p6" >/dev/null

OUT_MNT="${WORK}/out_root"
mkdir -p "$OUT_MNT"
mount "${OUT_LOOP}p1" "$OUT_MNT"
mkdir -p "${OUT_MNT}/boot/efi"
mount "${OUT_LOOP}p6" "${OUT_MNT}/boot/efi"

mount --bind /dev "${OUT_MNT}/dev"
mount -t proc proc "${OUT_MNT}/proc"
mount -t sysfs sysfs "${OUT_MNT}/sys"
CHROOT_BOUND_DIR="$OUT_MNT"

mkdir -p "${OUT_MNT}/boot/grub" "${OUT_MNT}/boot/efi/EFI/BOOT"

cat << EOF > "${OUT_MNT}/boot/grub/grub.cfg"
set default="0"
set timeout=3

insmod part_gpt
insmod ext2
search --no-floppy --fs-uuid --set=root ${SYS_UUID}

if loadfont /usr/share/grub/unicode.pf2 ; then
    set gfxmode=auto
    insmod all_video
    insmod gfxterm
    terminal_output gfxterm
fi

menuentry 'Pump It Up Infinity (${GPU_MODE})' --class pump --class gnu-linux --class gnu --class os {
    insmod gzio
    insmod part_gpt
    insmod ext2
    search --no-floppy --fs-uuid --set=root ${SYS_UUID}
    echo 'Loading Linux ${KVER}...'
    linux /boot/vmlinuz-${KVER} root=UUID=${SYS_UUID} ro ${GRUB_CMDLINE}
    initrd /boot/initrd.img-${KVER}
}

menuentry 'Pump It Up Infinity (Recovery / Verbose)' --class recovery --class gnu-linux --class gnu --class os {
    insmod gzio
    insmod part_gpt
    insmod ext2
    search --no-floppy --fs-uuid --set=root ${SYS_UUID}
    linux /boot/vmlinuz-${KVER} root=UUID=${SYS_UUID} ro single
    initrd /boot/initrd.img-${KVER}
}
EOF

cat << EOF > "${OUT_MNT}/boot/efi/EFI/BOOT/grub.cfg"
insmod part_gpt
insmod part_msdos
insmod ext2
insmod search_fs_uuid
search --no-floppy --fs-uuid --set=root ${SYS_UUID}
configfile (\$root)/boot/grub/grub.cfg
EOF

log "Installing dual GRUB2 bootloaders (Legacy BIOS i386-pc + UEFI x86_64-efi)..."
chroot "$OUT_MNT" /usr/bin/env OUT_LOOP="$OUT_LOOP" bash -euo pipefail -c '
grub-install --target=i386-pc --recheck --boot-directory=/boot "$OUT_LOOP"
grub-mkstandalone \
    -O x86_64-efi \
    -o /boot/efi/EFI/BOOT/BOOTX64.EFI \
    --modules="part_gpt part_msdos fat ext2 xfs search search_fs_uuid search_label linux normal boot configfile echo test gzio all_video efi_gop efi_uga gfxterm" \
    "boot/grub/grub.cfg=/boot/efi/EFI/BOOT/grub.cfg"
'

sync
unbind_chroot "$OUT_MNT"
umount "${OUT_MNT}/boot/efi"
umount "$OUT_MNT"
OUT_MNT=""

log "Running final filesystem & GPT verification..."
e2fsck_rc=0
e2fsck -f -y "${OUT_LOOP}p1" >/dev/null || e2fsck_rc=$?
[ "$e2fsck_rc" -le 1 ] || die "Final e2fsck failed (rc=${e2fsck_rc}) on output p1."
losetup -d "$OUT_LOOP"
OUT_LOOP=""

sgdisk -v "$OUTPUT" | grep -q "No problems found" || die "sgdisk -v reported issues on output image."

cat << EOF

===============================================================================
  SUCCESS! Pump It Up Infinity patched image created:
    Output      : ${OUTPUT}
    GPU Profile : ${GPU_MODE}$([ "$GPU_MODE" != "mesa" ] && echo " (NVIDIA ${NVIDIA_VER})")
    Kernel      : ${KVER} (Debian 12 Bookworm, XFS v4 enabled)
    Boot Mode   : Dual UEFI + Legacy BIOS (GPT)

  Console Login : root / piu   or   piu / piu (passwordless sudo)
  Keyboard Map  :
    P1 Panels   : Q (UL), E (UR), S (CN), Z (DL), C (DR)
    P2 Panels   : Numpad 7/9/5/1/3  or  U/O/J/M/.
    Operator    : F1/5 (Coin1), 6 (Coin2), F2 (Test), F3/9 (Service), F4 (Clear)

  IMPORTANT     : Disable UEFI Secure Boot on the target PC when using
                  nvidia-open or nvidia-legacy kernel modules.
===============================================================================
EOF
