#!/usr/bin/env bash
# =============================================================================
# NDAGOTECH AGENTIC USB™ — USB Flasher
# Usage: sudo bash scripts/flash-usb.sh /dev/sdX
# =============================================================================
set -euo pipefail
IFS=$'\n\t'

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"

CYAN="\033[0;36m"; GREEN="\033[0;32m"; RED="\033[0;31m"; YELLOW="\033[1;33m"; NC="\033[0m"
log()  { echo -e "${CYAN}[FLASH]${NC} $1"; }
ok()   { echo -e "${GREEN}[  OK ]${NC} $1"; }
warn() { echo -e "${YELLOW}[ WARN]${NC} $1"; }
fail() { echo -e "${RED}[ FAIL]${NC} $1"; exit 1; }

[[ $EUID -eq 0 ]] || fail "Run with sudo: sudo bash scripts/flash-usb.sh /dev/sdX"

TARGET="${1:-}"
ISO="$ROOT_DIR/ndago-usb.iso"

[[ -n "$TARGET" ]] || fail "Usage: sudo bash scripts/flash-usb.sh /dev/sdX"
[[ -b "$TARGET" ]] || fail "Not a block device: $TARGET  (run 'lsblk' to list drives)"
[[ -f "$ISO"    ]] || fail "ISO not found: $ISO  (run setup-parrot.sh first)"

# ── Safety: refuse NVMe ───────────────────────────────────────────────────────
if [[ "$TARGET" == *nvme* ]]; then
    fail "SAFETY ABORT: $TARGET is an NVMe drive. Only flash USB drives (/dev/sdX)."
fi

# ── Safety: refuse root filesystem drive ─────────────────────────────────────
ROOT_PKNAME="$(lsblk -no PKNAME "$(findmnt -n -o SOURCE /)" 2>/dev/null | head -1 || true)"
if [[ -n "$ROOT_PKNAME" && "/dev/$ROOT_PKNAME" == "$TARGET" ]]; then
    fail "SAFETY ABORT: $TARGET is your system root drive. Aborting."
fi

# ── Safety: warn if not removable ─────────────────────────────────────────────
DEV_NAME="$(basename "$TARGET")"
IS_REMOVABLE="$(cat "/sys/block/$DEV_NAME/removable" 2>/dev/null || echo 0)"
if [[ "$IS_REMOVABLE" != "1" ]]; then
    warn "$TARGET is NOT marked removable."
    warn "Verify this is your USB drive with: lsblk"
    read -r -p "Type YES to continue anyway: " CONFIRM
    [[ "$CONFIRM" == "YES" ]] || fail "Aborted."
fi

# ── Show info and confirm ──────────────────────────────────────────────────────
echo ""
log "Target : $TARGET"
lsblk "$TARGET"
log "ISO    : $ISO  ($(du -h "$ISO" | cut -f1))"
echo ""
warn "ALL DATA ON $TARGET WILL BE PERMANENTLY DESTROYED."
read -r -p "Type YES to flash: " CONFIRM
[[ "$CONFIRM" == "YES" ]] || fail "Aborted."

# ── Unmount all partitions ────────────────────────────────────────────────────
log "Unmounting $TARGET partitions..."
for part in "${TARGET}"?*; do
    umount "$part" 2>/dev/null && log "Unmounted $part" || true
done
sleep 1

# ── Flash ─────────────────────────────────────────────────────────────────────
log "Flashing (do not remove drive)..."
dd if="$ISO" of="$TARGET" bs=4M status=progress conv=fsync oflag=direct
sync

echo ""
ok "Flash complete!"
log "Safely eject: eject $TARGET"
log "Boot your device from USB — NDAGOTECH runtime starts automatically."
