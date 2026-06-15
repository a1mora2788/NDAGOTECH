#!/usr/bin/env bash
# =============================================================================
# NDAGOTECH AGENTIC USB™ — ISO Builder
# Builds a bootable hybrid ISO: debootstrap → squashfs → grub → xorriso
# =============================================================================
set -euo pipefail
IFS=$'\n\t'

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"

CYAN="\033[0;36m"; GREEN="\033[0;32m"; RED="\033[0;31m"; NC="\033[0m"
log()  { echo -e "${CYAN}[BUILD]${NC} $1"; }
ok()   { echo -e "${GREEN}[  OK ]${NC} $1"; }
fail() { echo -e "${RED}[ FAIL]${NC} $1"; exit 1; }

[[ $EUID -eq 0 ]] || fail "Run with sudo"

ISO_OUT="$ROOT_DIR/ndago-usb.iso"
WORK_DIR="$(mktemp -d /tmp/ndago-build-XXXXXX)"
CHROOT_DIR="$WORK_DIR/chroot"
ISO_DIR="$WORK_DIR/iso"

cleanup() {
    log "Cleaning up build workspace..."
    for mnt in proc sys dev/pts dev; do
        umount -lf "$CHROOT_DIR/$mnt" 2>/dev/null || true
    done
    rm -rf "$WORK_DIR"
}
trap cleanup EXIT

log "Build workspace: $WORK_DIR"
mkdir -p "$CHROOT_DIR" "$ISO_DIR/live" "$ISO_DIR/boot/grub"

# ── Bootstrap minimal Debian 12 ───────────────────────────────────────────────
log "Bootstrapping Debian 12 (bookworm)..."
debootstrap --arch=amd64 --variant=minbase bookworm "$CHROOT_DIR" \
    http://deb.debian.org/debian/ || fail "debootstrap failed"
ok "Debian 12 bootstrapped"

# ── Bind kernel filesystems ───────────────────────────────────────────────────
mount --bind /dev     "$CHROOT_DIR/dev"
mount --bind /dev/pts "$CHROOT_DIR/dev/pts"
mount -t proc  proc  "$CHROOT_DIR/proc"
mount -t sysfs sysfs "$CHROOT_DIR/sys"

# ── Install packages in chroot ────────────────────────────────────────────────
log "Installing packages in chroot..."
chroot "$CHROOT_DIR" /bin/bash -c "
    export DEBIAN_FRONTEND=noninteractive
    apt-get update -qq
    apt-get install -y --no-install-recommends \
        linux-image-amd64 live-boot systemd systemd-sysv \
        openssl ca-certificates iproute2 net-tools \
        curl bash coreutils util-linux
    apt-get clean
    rm -rf /var/lib/apt/lists/*
"
ok "Chroot packages installed"

# ── Copy firmware overlay into chroot ─────────────────────────────────────────
log "Copying firmware overlay into chroot..."
OVERLAY="$ROOT_DIR/firmware/overlay"
cp -a "$OVERLAY/." "$CHROOT_DIR/"
mkdir -p "$CHROOT_DIR/opt/ndago/bin" \
         "$CHROOT_DIR/opt/ndago/models" \
         "$CHROOT_DIR/etc/ndago"
ok "Overlay copied"

# ── Enable ndago-runtime service ──────────────────────────────────────────────
log "Enabling ndago-runtime service..."
chroot "$CHROOT_DIR" /bin/bash -c \
    "systemctl enable ndago-runtime.service 2>/dev/null || true"
ok "Service enabled"

# ── Unmount kernel filesystems ────────────────────────────────────────────────
for mnt in proc sys dev/pts dev; do
    umount -lf "$CHROOT_DIR/$mnt" 2>/dev/null || true
done

# ── Build squashfs ────────────────────────────────────────────────────────────
log "Building squashfs (this takes a few minutes)..."
mksquashfs "$CHROOT_DIR" "$ISO_DIR/live/filesystem.squashfs" \
    -comp xz -Xbcj x86 -b 1M -no-progress || fail "mksquashfs failed"
ok "squashfs: $(du -h "$ISO_DIR/live/filesystem.squashfs" | cut -f1)"

# ── Copy kernel + initrd ──────────────────────────────────────────────────────
log "Copying kernel and initrd..."
VMLINUZ="$(find "$CHROOT_DIR/boot" -name 'vmlinuz-*' | sort | tail -1)"
INITRD="$(find  "$CHROOT_DIR/boot" -name 'initrd.img-*' | sort | tail -1)"
[[ -f "$VMLINUZ" ]] || fail "vmlinuz not found — did linux-image-amd64 install?"
[[ -f "$INITRD"  ]] || fail "initrd not found"
cp "$VMLINUZ" "$ISO_DIR/boot/vmlinuz"
cp "$INITRD"  "$ISO_DIR/boot/initrd.img"
ok "Kernel: $(basename "$VMLINUZ")"

# ── Write GRUB config ─────────────────────────────────────────────────────────
cat > "$ISO_DIR/boot/grub/grub.cfg" <<'GRUB'
set timeout=5
set default=0

menuentry "NDAGOTECH AGENTIC USB™" {
    linux  /boot/vmlinuz boot=live quiet splash
    initrd /boot/initrd.img
}

menuentry "NDAGOTECH AGENTIC USB™ (verbose)" {
    linux  /boot/vmlinuz boot=live
    initrd /boot/initrd.img
}
GRUB
ok "GRUB config written"

# ── Build BIOS boot image ─────────────────────────────────────────────────────
log "Building GRUB BIOS standalone image..."
grub-mkstandalone \
    --format=i386-pc \
    --output="$WORK_DIR/core.img" \
    --install-modules="linux normal iso9660 biosdisk memdisk search tar ls" \
    --modules="linux normal iso9660 biosdisk search" \
    --locales="" --fonts="" \
    "boot/grub/grub.cfg=$ISO_DIR/boot/grub/grub.cfg"

cat /usr/lib/grub/i386-pc/cdboot.img "$WORK_DIR/core.img" > "$ISO_DIR/boot/grub/bios.img"
ok "BIOS boot image created"

# ── Build hybrid ISO with xorriso ─────────────────────────────────────────────
log "Building hybrid ISO..."
xorriso -as mkisofs \
    -iso-level 3 \
    -full-iso9660-filenames \
    -volid "NDAGO_AGENTIC_USB" \
    -eltorito-boot boot/grub/bios.img \
    -no-emul-boot \
    -boot-load-size 4 \
    -boot-info-table \
    --eltorito-catalog boot/grub/boot.cat \
    --grub2-boot-info \
    --grub2-mbr /usr/lib/grub/i386-pc/boot_hybrid.img \
    -output "$ISO_OUT" \
    "$ISO_DIR" \
    || fail "xorriso failed"

ok "ISO built: $ISO_OUT  ($(du -h "$ISO_OUT" | cut -f1))"
