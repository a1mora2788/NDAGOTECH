#!/usr/bin/env bash
# =============================================================================
# NDAGOTECH AGENTIC USB™ v3.0.0 — debootstrap TRUE PLUG-AND-PLAY build
# Installs real Debian 13 (trixie) directly onto USB — no Live ISO.
# Boot the USB → AI starts automatically. ZERO typing required.
# Usage: sudo bash ndago-build-v3.sh /dev/sdX
# Build time: ~25-35 min depending on internet speed and USB write speed.
# =============================================================================
set -euo pipefail
IFS=$'\n\t'

CYAN="\033[0;36m"; GREEN="\033[0;32m"; RED="\033[0;31m"; YELLOW="\033[1;33m"; BOLD="\033[1m"; NC="\033[0m"
log()  { echo -e "${CYAN}[NDAGO]${NC} $1"; }
ok()   { echo -e "${GREEN}[  OK ]${NC} $1"; }
warn() { echo -e "${YELLOW}[ WARN]${NC} $1"; }
fail() { echo -e "${RED}[ FAIL]${NC} $1"; exit 1; }
step() { echo -e "\n${CYAN}${BOLD}━━━ Step $1/8: $2 ━━━${NC}"; }

[[ $EUID -eq 0 ]] || fail "Run with sudo: sudo bash ndago-build-v3.sh /dev/sdX"

TARGET="${1:-}"
CHROOT="/mnt/ndago-chroot"
DEBIAN_MIRROR="http://deb.debian.org/debian/"
DEBIAN_RELEASE="trixie"

[[ -n "$TARGET" ]] || fail "Usage: sudo bash ndago-build-v3.sh /dev/sdX"
[[ -b "$TARGET" ]] || fail "Not a block device: $TARGET  (check: lsblk)"
[[ "$TARGET" == *nvme* ]] && fail "SAFETY ABORT: NVMe drives not supported. Use /dev/sdX."

ROOT_DEV="$(lsblk -no PKNAME "$(findmnt -n -o SOURCE /)" 2>/dev/null | head -1 || true)"
[[ -n "$ROOT_DEV" && "/dev/$ROOT_DEV" == "$TARGET" ]] && fail "SAFETY ABORT: $TARGET is your system drive!"

DEV_NAME="$(basename "$TARGET")"
EFI_PART="${TARGET}1"
ROOT_PART="${TARGET}2"

# ── Cleanup trap ──────────────────────────────────────────────────────────────
cleanup() {
    log "Unmounting all chroot mounts..."
    for m in "$CHROOT/dev/pts" "$CHROOT/dev" "$CHROOT/proc" "$CHROOT/sys" "$CHROOT/boot/efi"; do
        mountpoint -q "$m" 2>/dev/null && umount -l "$m" 2>/dev/null || true
    done
    mountpoint -q "$CHROOT" 2>/dev/null && umount -l "$CHROOT" 2>/dev/null || true
}
trap cleanup EXIT

# ── Step 1: Prerequisites ─────────────────────────────────────────────────────
step 1 "Installing build prerequisites on Parrot..."
apt-get update -qq
apt-get install -y --no-install-recommends \
    debootstrap \
    grub-pc-bin \
    grub-efi-amd64-bin \
    dosfstools \
    e2fsprogs \
    util-linux
ok "debootstrap, grub-pc-bin, grub-efi, dosfstools, e2fsprogs — all ready"

# ── Step 2: Partition USB ─────────────────────────────────────────────────────
step 2 "Wiping and partitioning $TARGET..."
echo ""
warn "ALL DATA ON $TARGET WILL BE PERMANENTLY ERASED."
lsblk "$TARGET"
echo ""
read -r -p "Type YES to wipe and build: " CONFIRM
[[ "$CONFIRM" == "YES" ]] || fail "Aborted by user."

# Unmount anything on target
for part in "${TARGET}"?* "${TARGET}"p?*; do
    [[ -b "$part" ]] && umount "$part" 2>/dev/null || true
done

# GPT: 512MB EFI (FAT32) + rest for Debian root (ext4)
log "Creating GPT partition table..."
sfdisk --wipe=always --wipe-partitions=always "$TARGET" << 'SFDISK'
label: gpt
1 : start=2048, size=1048576, type=C12A7328-F81F-11D2-BA4B-00A0C93EC93B, name="NDAGO-EFI"
2 : start=+,    size=+,       type=0FC63DAF-8483-4772-8E79-3D69D8477DE4, name="ndago-root"
SFDISK

partprobe "$TARGET" 2>/dev/null || true
sleep 3
[[ -b "$EFI_PART"  ]] || fail "EFI partition $EFI_PART not found after partprobe."
[[ -b "$ROOT_PART" ]] || fail "Root partition $ROOT_PART not found after partprobe."

log "Formatting EFI as FAT32..."
mkfs.fat -F 32 -n "NDAGO-EFI" "$EFI_PART"
log "Formatting root as ext4..."
mkfs.ext4 -L "ndago-root" -F "$ROOT_PART"
ok "Partitions: ${EFI_PART}=512MB FAT32  ${ROOT_PART}=$(lsblk -no SIZE "$ROOT_PART") ext4"

# ── Step 3: debootstrap ───────────────────────────────────────────────────────
step 3 "Installing Debian 13 trixie base system (~300MB download, ~5 min)..."
mkdir -p "$CHROOT"
mount "$ROOT_PART" "$CHROOT"
mkdir -p "$CHROOT/boot/efi"
mount "$EFI_PART" "$CHROOT/boot/efi"

debootstrap --arch=amd64 "$DEBIAN_RELEASE" "$CHROOT" "$DEBIAN_MIRROR"
ok "Debian 13 trixie base installed at $CHROOT"

# Bind mounts for chroot
mount --bind    /dev      "$CHROOT/dev"
mount --bind    /dev/pts  "$CHROOT/dev/pts"
mount -t proc   proc      "$CHROOT/proc"
mount -t sysfs  sysfs     "$CHROOT/sys"

# ── Step 4: System configuration ─────────────────────────────────────────────
step 4 "Configuring system inside chroot (kernel, GRUB, user, locale)..."

# fstab
EFI_UUID="$(blkid -s UUID -o value "$EFI_PART")"
ROOT_UUID="$(blkid -s UUID -o value "$ROOT_PART")"
cat > "$CHROOT/etc/fstab" << FSTAB
# NDAGOTECH AGENTIC USB™ fstab
UUID=${ROOT_UUID}  /          ext4  errors=remount-ro  0  1
UUID=${EFI_UUID}   /boot/efi  vfat  umask=0077         0  1
tmpfs              /tmp       tmpfs defaults,nosuid,nodev  0  0
FSTAB

# Hostname
echo "ndagotech" > "$CHROOT/etc/hostname"
cat > "$CHROOT/etc/hosts" << 'HOSTS'
127.0.0.1   localhost
127.0.1.1   ndagotech
::1         localhost ip6-localhost ip6-loopback
HOSTS

# Locale
echo "en_US.UTF-8 UTF-8" > "$CHROOT/etc/locale.gen"
chroot "$CHROOT" locale-gen
echo "LANG=en_US.UTF-8" > "$CHROOT/etc/default/locale"

# APT sources
cat > "$CHROOT/etc/apt/sources.list" << 'APT'
deb http://deb.debian.org/debian trixie main contrib non-free non-free-firmware
deb http://security.debian.org/debian-security trixie-security main contrib non-free
APT

# Install kernel + bootloader + tools inside chroot
log "Installing kernel, GRUB, systemd, network tools (~10 min)..."
chroot "$CHROOT" apt-get update -qq
DEBIAN_FRONTEND=noninteractive chroot "$CHROOT" apt-get install -y \
    linux-image-amd64 \
    systemd-sysv \
    grub-efi-amd64 \
    grub-pc-bin \
    sudo \
    curl \
    wget \
    iproute2 \
    net-tools \
    --no-install-recommends
ok "Kernel and system packages installed"

# Create ndago user with sudo, auto-login on tty1
chroot "$CHROOT" useradd -m -s /bin/bash -G sudo ndago 2>/dev/null || true
echo "ndago:ndago" | chroot "$CHROOT" chpasswd
mkdir -p "$CHROOT/etc/systemd/system/getty@tty1.service.d"
cat > "$CHROOT/etc/systemd/system/getty@tty1.service.d/autologin.conf" << 'AUTOLOGIN'
[Service]
ExecStart=
ExecStart=-/sbin/agetty --autologin ndago --noclear %I $TERM
AUTOLOGIN
ok "User 'ndago' created, autologin enabled"

# ── Step 5: Stage NDAGOTECH runtime, model, libs ─────────────────────────────
step 5 "Staging NDAGOTECH runtime, model, and libraries..."
mkdir -p \
    "$CHROOT/usr/local/bin" \
    "$CHROOT/usr/local/lib" \
    "$CHROOT/opt/ndago/models" \
    "$CHROOT/etc/ndago" \
    "$CHROOT/var/log/ndago"

# ndago-runtime binary
BINARY=""
for p in /opt/ndago/bin/ndago-runtime /usr/local/bin/ndago-runtime ~/NDAGOTECH/target/release/ndago-runtime; do
    [[ -x "$p" ]] && BINARY="$p" && break
done
if [[ -n "$BINARY" ]]; then
    install -m 755 "$BINARY" "$CHROOT/usr/local/bin/ndago-runtime"
    ok "ndago-runtime: $(du -h "$CHROOT/usr/local/bin/ndago-runtime" | cut -f1)"
else
    warn "ndago-runtime not found — build with: cd ~/NDAGOTECH && cargo build --release"
fi

# llama-cli + shared libs
if [[ -f /opt/ndago/bin/llama-cli ]]; then
    install -m 755 /opt/ndago/bin/llama-cli "$CHROOT/usr/local/bin/llama-cli"
    find /opt/ndago/bin -name "*.so*" \
        -exec install -m 755 {} "$CHROOT/usr/local/lib/" \; 2>/dev/null || true
    ok "llama-cli + libs ✅"
elif command -v llama-cli &>/dev/null; then
    install -m 755 "$(command -v llama-cli)" "$CHROOT/usr/local/bin/llama-cli"
    ok "llama-cli (system) ✅"
else
    warn "llama-cli not found"
fi

# ldconfig inside chroot
echo "/usr/local/lib" > "$CHROOT/etc/ld.so.conf.d/ndago.conf"
chroot "$CHROOT" ldconfig

# Phi-3-Mini model with live progress bar
MODEL_DST="$CHROOT/opt/ndago/models/phi-3-mini.gguf"
MODEL_SRC=""
for p in /opt/ndago/models/phi-3-mini.gguf ~/NDAGOTECH/models/phi-3-mini.gguf; do
    [[ -f "$p" ]] && MODEL_SRC="$p" && break
done
if [[ -f "$MODEL_DST" ]]; then
    ok "Model already staged: $(du -h "$MODEL_DST" | cut -f1)"
elif [[ -n "$MODEL_SRC" ]]; then
    MODEL_TOTAL="$(du -h "$MODEL_SRC" | cut -f1)"
    log "Copying model ($MODEL_TOTAL) to USB — this takes ~5-10 min at USB write speed..."
    cp --no-preserve=all "$MODEL_SRC" "$MODEL_DST" &
    CP_PID=$!
    while kill -0 $CP_PID 2>/dev/null; do
        SZ="$(du -sh "$MODEL_DST" 2>/dev/null | cut -f1 || echo "0")"
        echo -ne "\r   ${CYAN}[NDAGO]${NC} Copying model: ${SZ} / ${MODEL_TOTAL}..."
        sleep 2
    done
    echo ""
    wait $CP_PID
    ok "Model ✅ $(du -h "$MODEL_DST" | cut -f1)"
else
    warn "Model not found — run: sudo bash scripts/download-model.sh phi-3-mini"
fi

# ── Step 6: Config, autostart service ────────────────────────────────────────
step 6 "Writing config and enabling systemd autostart..."

# config.toml
cat > "$CHROOT/etc/ndago/config.toml" << 'CONFIG'
[server]
bind = "0.0.0.0:8420"
workers = 4

[model]
path = "/opt/ndago/models/phi-3-mini.gguf"
context_size = 4096
gpu_layers = 0

[auth]
enabled = false
CONFIG
ok "config.toml ✅"

# Start wrapper script
cat > "$CHROOT/usr/local/bin/ndago-start.sh" << 'STARTSH'
#!/usr/bin/env bash
export LD_LIBRARY_PATH="/usr/local/lib:$LD_LIBRARY_PATH"
mkdir -p /var/log/ndago
echo "[$(date '+%Y-%m-%d %H:%M:%S')] ndago-runtime starting..." >> /var/log/ndago/startup.log
exec /usr/local/bin/ndago-runtime --config /etc/ndago/config.toml \
    >> /var/log/ndago/runtime.log 2>&1
STARTSH
chmod +x "$CHROOT/usr/local/bin/ndago-start.sh"
ok "ndago-start.sh ✅"

# systemd service
cat > "$CHROOT/etc/systemd/system/ndago-runtime.service" << 'SERVICE'
[Unit]
Description=NDAGOTECH AGENTIC USB(TM) AI Runtime
After=local-fs.target
Wants=local-fs.target

[Service]
Type=simple
ExecStart=/usr/local/bin/ndago-start.sh
Restart=on-failure
RestartSec=10
Environment=LD_LIBRARY_PATH=/usr/local/lib
StandardOutput=append:/var/log/ndago/runtime.log
StandardError=append:/var/log/ndago/runtime.log

[Install]
WantedBy=multi-user.target
SERVICE

chroot "$CHROOT" systemctl enable ndago-runtime.service
ok "ndago-runtime.service enabled ✅ — will start on every boot"

# Login banner
cat > "$CHROOT/etc/issue" << 'BANNER'

  ⚡  NDAGOTECH AGENTIC USB(TM) v1.1.0
  ──────────────────────────────────────
  AI Runtime  : http://localhost:8420
  Health check: curl http://localhost:8420/api/health
  Logs        : /var/log/ndago/runtime.log

BANNER
ok "Login banner set ✅"

# ── Step 7: GRUB bootloader ───────────────────────────────────────────────────
step 7 "Installing GRUB bootloader (UEFI + BIOS legacy)..."

# GRUB config
cat > "$CHROOT/etc/default/grub" << 'GRUBCFG'
GRUB_DEFAULT=0
GRUB_TIMEOUT=3
GRUB_TIMEOUT_STYLE=countdown
GRUB_DISTRIBUTOR="NDAGOTECH AGENTIC USB"
GRUB_CMDLINE_LINUX_DEFAULT="quiet"
GRUB_CMDLINE_LINUX=""
GRUBCFG

# UEFI install
chroot "$CHROOT" grub-install \
    --target=x86_64-efi \
    --efi-directory=/boot/efi \
    --bootloader-id=NDAGOTECH \
    --removable \
    --no-nvram \
    "$TARGET" \
    && ok "UEFI GRUB ✅" \
    || warn "UEFI GRUB failed — BIOS boot will still work"

# BIOS legacy install (works on older machines)
chroot "$CHROOT" grub-install \
    --target=i386-pc \
    "$TARGET" \
    && ok "BIOS GRUB ✅" \
    || warn "BIOS GRUB failed — UEFI boot will still work"

chroot "$CHROOT" update-grub
ok "GRUB config generated ✅"

# ── Step 8: Final verify and eject ───────────────────────────────────────────
step 8 "Final verification and safe eject..."

PASS=0; FAIL=0
check() {
    if [[ -e "$1" ]]; then
        ok "$2 ✅"
        ((PASS++))
    else
        warn "$2 ❌ MISSING"
        ((FAIL++))
    fi
}
check "$CHROOT/usr/local/bin/ndago-runtime"           "ndago-runtime binary"
check "$CHROOT/usr/local/bin/llama-cli"               "llama-cli binary"
check "$CHROOT/opt/ndago/models/phi-3-mini.gguf"     "Phi-3-Mini model"
check "$CHROOT/etc/ndago/config.toml"                 "config.toml"
check "$CHROOT/etc/systemd/system/ndago-runtime.service" "systemd service"
check "$CHROOT/etc/systemd/system/multi-user.target.wants/ndago-runtime.service" "service enabled"
check "$CHROOT/boot/grub/grub.cfg"                    "GRUB config"
check "$CHROOT/boot/efi/EFI"                          "UEFI EFI folder"

# Safe unmount
sync
for m in "$CHROOT/dev/pts" "$CHROOT/dev" "$CHROOT/proc" "$CHROOT/sys" "$CHROOT/boot/efi"; do
    mountpoint -q "$m" && umount "$m" 2>/dev/null || true
done
umount "$CHROOT"

echo ""
if [[ "$FAIL" -eq 0 ]]; then
    ok "═══════════════════════════════════════════════════════"
    ok "  NDAGOTECH AGENTIC USB™ v3.0.0 — ALL ${PASS}/8 CHECKS PASSED"
    ok "═══════════════════════════════════════════════════════"
else
    warn "  ${PASS} passed / ${FAIL} missing — review warnings above"
fi
echo ""
log "USB partition layout:"
lsblk "$TARGET"
echo ""
log "  1.  eject $TARGET"
log "  2.  Plug into any x86_64 machine with 4GB+ RAM"
log "  3.  Reboot → press F12 (or Del/F2) → select USB"
log "  4.  Debian 13 boots in ~45 seconds"
log "  5.  AI starts AUTOMATICALLY — no typing"
log "  6.  Test: curl http://localhost:8420/api/health"
log "  7.  Logs: /var/log/ndago/runtime.log"
echo ""
log "  ✅  ZERO TYPING REQUIRED ON BOOTED MACHINE."
