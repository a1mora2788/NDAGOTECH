#!/usr/bin/env bash
# NDAGOTECH AGENTIC USB™ v3.0.0 — debootstrap TRUE PLUG-AND-PLAY
# Installs real Debian 13 (trixie) directly onto USB. ZERO typing on boot.
# Usage: sudo bash ndago-build-v3.sh /dev/sdX
set -euo pipefail; IFS=$'\n\t'
CYAN="\033[0;36m"; GREEN="\033[0;32m"; RED="\033[0;31m"; YELLOW="\033[1;33m"; BOLD="\033[1m"; NC="\033[0m"
log()  { echo -e "${CYAN}[NDAGO]${NC} $1"; }
ok()   { echo -e "${GREEN}[  OK ]${NC} $1"; }
warn() { echo -e "${YELLOW}[ WARN]${NC} $1"; }
fail() { echo -e "${RED}[ FAIL]${NC} $1"; exit 1; }
step() { echo -e "\n${CYAN}${BOLD}━━━ Step $1/8: $2 ━━━${NC}"; }
[[ $EUID -eq 0 ]] || fail "Run with sudo: sudo bash ndago-build-v3.sh /dev/sdX"
TARGET="${1:-}"; CHROOT="/mnt/ndago-chroot"
[[ -n "$TARGET" ]] || fail "Usage: sudo bash ndago-build-v3.sh /dev/sdX"
[[ -b "$TARGET" ]] || fail "Not a block device: $TARGET"
[[ "$TARGET" == *nvme* ]] && fail "SAFETY ABORT: NVMe not supported."
ROOT_DEV="$(lsblk -no PKNAME "$(findmnt -n -o SOURCE /)" 2>/dev/null | head -1 || true)"
[[ -n "$ROOT_DEV" && "/dev/$ROOT_DEV" == "$TARGET" ]] && fail "SAFETY ABORT: That is your system drive!"
EFI_PART="${TARGET}1"; ROOT_PART="${TARGET}2"
cleanup() {
    for m in "$CHROOT/dev/pts" "$CHROOT/dev" "$CHROOT/proc" "$CHROOT/sys" "$CHROOT/boot/efi"; do
        mountpoint -q "$m" 2>/dev/null && umount -l "$m" 2>/dev/null || true
    done
    mountpoint -q "$CHROOT" 2>/dev/null && umount -l "$CHROOT" 2>/dev/null || true
}
trap cleanup EXIT
step 1 "Installing prerequisites..."
apt-get update -qq
apt-get install -y --no-install-recommends debootstrap grub-pc-bin grub-efi-amd64-bin dosfstools e2fsprogs util-linux
ok "All prerequisites ready"
step 2 "Wiping and partitioning $TARGET..."
warn "ALL DATA ON $TARGET WILL BE PERMANENTLY ERASED."; lsblk "$TARGET"; echo ""
read -r -p "Type YES to wipe and build: " CONFIRM
[[ "$CONFIRM" == "YES" ]] || fail "Aborted."
for part in "${TARGET}"?* "${TARGET}"p?*; do [[ -b "$part" ]] && umount "$part" 2>/dev/null || true; done
sfdisk --wipe=always --wipe-partitions=always "$TARGET" << 'SFDISK'
label: gpt
1 : start=2048, size=1048576, type=C12A7328-F81F-11D2-BA4B-00A0C93EC93B, name="NDAGO-EFI"
2 : start=+,    size=+,       type=0FC63DAF-8483-4772-8E79-3D69D8477DE4, name="ndago-root"
SFDISK
partprobe "$TARGET" 2>/dev/null || true; sleep 3
[[ -b "$EFI_PART" ]]  || fail "EFI partition not found."
[[ -b "$ROOT_PART" ]] || fail "Root partition not found."
mkfs.fat -F 32 -n "NDAGO-EFI" "$EFI_PART"
mkfs.ext4 -L "ndago-root" -F "$ROOT_PART"
ok "EFI=512MB FAT32  root=$(lsblk -no SIZE "$ROOT_PART") ext4"
step 3 "Installing Debian 13 trixie (~300MB, ~5 min)..."
mkdir -p "$CHROOT"; mount "$ROOT_PART" "$CHROOT"
mkdir -p "$CHROOT/boot/efi"; mount "$EFI_PART" "$CHROOT/boot/efi"
debootstrap --arch=amd64 trixie "$CHROOT" http://deb.debian.org/debian/
ok "Debian 13 base installed"
mount --bind /dev "$CHROOT/dev"; mount --bind /dev/pts "$CHROOT/dev/pts"
mount -t proc proc "$CHROOT/proc"; mount -t sysfs sysfs "$CHROOT/sys"
step 4 "Configuring kernel, GRUB, user, locale (~10 min)..."
EFI_UUID="$(blkid -s UUID -o value "$EFI_PART")"
ROOT_UUID="$(blkid -s UUID -o value "$ROOT_PART")"
cat > "$CHROOT/etc/fstab" << FSTAB
UUID=${ROOT_UUID}  /          ext4  errors=remount-ro  0  1
UUID=${EFI_UUID}   /boot/efi  vfat  umask=0077         0  1
tmpfs              /tmp       tmpfs defaults,nosuid,nodev  0  0
FSTAB
echo "ndagotech" > "$CHROOT/etc/hostname"
printf '127.0.0.1 localhost\n127.0.1.1 ndagotech\n::1 localhost\n' > "$CHROOT/etc/hosts"
echo "en_US.UTF-8 UTF-8" > "$CHROOT/etc/locale.gen"; chroot "$CHROOT" locale-gen
echo "LANG=en_US.UTF-8" > "$CHROOT/etc/default/locale"
cat > "$CHROOT/etc/apt/sources.list" << 'APT'
deb http://deb.debian.org/debian trixie main contrib non-free non-free-firmware
deb http://security.debian.org/debian-security trixie-security main contrib non-free
APT
chroot "$CHROOT" apt-get update -qq
DEBIAN_FRONTEND=noninteractive chroot "$CHROOT" apt-get install -y linux-image-amd64 systemd-sysv grub-efi-amd64 grub-pc-bin sudo curl wget iproute2 net-tools --no-install-recommends
chroot "$CHROOT" useradd -m -s /bin/bash -G sudo ndago 2>/dev/null || true
echo "ndago:ndago" | chroot "$CHROOT" chpasswd
mkdir -p "$CHROOT/etc/systemd/system/getty@tty1.service.d"
printf '[Service]\nExecStart=\nExecStart=-/sbin/agetty --autologin ndago --noclear %%I $TERM\n' \
    > "$CHROOT/etc/systemd/system/getty@tty1.service.d/autologin.conf"
ok "System configured — autologin as ndago"
step 5 "Staging runtime, model, libs..."
mkdir -p "$CHROOT/usr/local/bin" "$CHROOT/usr/local/lib" "$CHROOT/opt/ndago/models" "$CHROOT/etc/ndago" "$CHROOT/var/log/ndago"
BINARY=""
for p in /opt/ndago/bin/ndago-runtime /usr/local/bin/ndago-runtime ~/NDAGOTECH/target/release/ndago-runtime; do
    [[ -x "$p" ]] && BINARY="$p" && break
done
[[ -n "$BINARY" ]] && { install -m 755 "$BINARY" "$CHROOT/usr/local/bin/ndago-runtime"; ok "ndago-runtime ✅"; } || warn "ndago-runtime not found"
if [[ -f /opt/ndago/bin/llama-cli ]]; then
    install -m 755 /opt/ndago/bin/llama-cli "$CHROOT/usr/local/bin/llama-cli"
    find /opt/ndago/bin -name "*.so*" -exec install -m 755 {} "$CHROOT/usr/local/lib/" \; 2>/dev/null || true
    ok "llama-cli + libs ✅"
fi
echo "/usr/local/lib" > "$CHROOT/etc/ld.so.conf.d/ndago.conf"; chroot "$CHROOT" ldconfig
MODEL_SRC=""; MODEL_DST="$CHROOT/opt/ndago/models/phi-3-mini.gguf"
for p in /opt/ndago/models/phi-3-mini.gguf ~/NDAGOTECH/models/phi-3-mini.gguf; do [[ -f "$p" ]] && MODEL_SRC="$p" && break; done
if [[ -f "$MODEL_DST" ]]; then ok "Model already staged"
elif [[ -n "$MODEL_SRC" ]]; then
    log "Copying model (~5-10 min at USB speed)..."
    cp --no-preserve=all "$MODEL_SRC" "$MODEL_DST" &
    CP_PID=$!
    while kill -0 $CP_PID 2>/dev/null; do
        echo -ne "\r   [NDAGO] $(du -sh "$MODEL_DST" 2>/dev/null | cut -f1) / $(du -h "$MODEL_SRC" | cut -f1)..."; sleep 2
    done; echo ""; wait $CP_PID; ok "Model ✅"
else warn "Model not found — run: sudo bash scripts/download-model.sh phi-3-mini"; fi
step 6 "Writing config and enabling autostart..."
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
cat > "$CHROOT/usr/local/bin/ndago-start.sh" << 'STARTSH'
#!/usr/bin/env bash
export LD_LIBRARY_PATH="/usr/local/lib:$LD_LIBRARY_PATH"
mkdir -p /var/log/ndago
echo "[$(date '+%Y-%m-%d %H:%M:%S')] starting..." >> /var/log/ndago/startup.log
exec /usr/local/bin/ndago-runtime --config /etc/ndago/config.toml >> /var/log/ndago/runtime.log 2>&1
STARTSH
chmod +x "$CHROOT/usr/local/bin/ndago-start.sh"
cat > "$CHROOT/etc/systemd/system/ndago-runtime.service" << 'SERVICE'
[Unit]
Description=NDAGOTECH AGENTIC USB AI Runtime
After=local-fs.target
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
ok "ndago-runtime.service enabled — starts automatically on every boot ✅"
printf '\n  NDAGOTECH AGENTIC USB v1.1.0\n  API: http://localhost:8420\n  curl http://localhost:8420/api/health\n\n' > "$CHROOT/etc/issue"
step 7 "Installing GRUB (UEFI + BIOS)..."
cat > "$CHROOT/etc/default/grub" << 'GRUBCFG'
GRUB_DEFAULT=0
GRUB_TIMEOUT=3
GRUB_TIMEOUT_STYLE=countdown
GRUB_DISTRIBUTOR="NDAGOTECH AGENTIC USB"
GRUB_CMDLINE_LINUX_DEFAULT="quiet"
GRUB_CMDLINE_LINUX=""
GRUBCFG
chroot "$CHROOT" grub-install --target=x86_64-efi --efi-directory=/boot/efi --bootloader-id=NDAGOTECH --removable --no-nvram "$TARGET" && ok "UEFI GRUB ✅" || warn "UEFI failed"
chroot "$CHROOT" grub-install --target=i386-pc "$TARGET" && ok "BIOS GRUB ✅" || warn "BIOS failed"
chroot "$CHROOT" update-grub
step 8 "Final verification..."
PASS=0; FAIL=0
check() { [[ -e "$1" ]] && { ok "$2 ✅"; ((PASS++)); } || { warn "$2 MISSING ❌"; ((FAIL++)); }; }
check "$CHROOT/usr/local/bin/ndago-runtime"                                        "ndago-runtime"
check "$CHROOT/usr/local/bin/llama-cli"                                            "llama-cli"
check "$CHROOT/opt/ndago/models/phi-3-mini.gguf"                                  "phi-3-mini model"
check "$CHROOT/etc/ndago/config.toml"                                              "config.toml"
check "$CHROOT/etc/systemd/system/ndago-runtime.service"                          "systemd service"
check "$CHROOT/etc/systemd/system/multi-user.target.wants/ndago-runtime.service"  "service enabled"
check "$CHROOT/boot/grub/grub.cfg"                                                 "GRUB config"
check "$CHROOT/boot/efi/EFI"                                                       "UEFI EFI folder"
sync
[[ "$FAIL" -eq 0 ]] && ok "ALL ${PASS}/8 CHECKS PASSED" || warn "${PASS} passed / ${FAIL} missing"
lsblk "$TARGET"
log "  eject $TARGET  →  plug in  →  F12  →  select USB"
log "  Debian 13 boots → AI starts automatically → ZERO typing"
log "  curl http://localhost:8420/api/health"
