#!/usr/bin/env bash
# =============================================================================
# NDAGOTECH AGENTIC USB™ — Quick Build v1.5.0
# FIX: Uses sfdisk instead of parted — no block size errors on ISO9660 disks
# Usage: sudo bash ndago-quick-build.sh /dev/sdX
# =============================================================================
set -euo pipefail
IFS=$'\n\t'

CYAN="\033[0;36m"; GREEN="\033[0;32m"; RED="\033[0;31m"; YELLOW="\033[1;33m"; NC="\033[0m"
log()  { echo -e "${CYAN}[NDAGO]${NC} $1"; }
ok()   { echo -e "${GREEN}[  OK ]${NC} $1"; }
warn() { echo -e "${YELLOW}[ WARN]${NC} $1"; }
fail() { echo -e "${RED}[ FAIL]${NC} $1"; exit 1; }
step() { echo -e "\n${CYAN}━━━ Step $1/7: $2 ━━━${NC}"; }

[[ $EUID -eq 0 ]] || fail "Run with sudo: sudo bash ndago-quick-build.sh /dev/sdX"

TARGET="${1:-}"
MODEL="${MODEL:-phi-3-mini}"
ISO_PATH="/tmp/debian-live-base.iso"
ISO_URL="https://cdimage.debian.org/pub/debian-cd/current-live/amd64/iso-hybrid/debian-live-13.4.0-amd64-standard.iso"
ISO_MIN_BYTES=524288000
DATA_MOUNT="/mnt/ndago-data"

[[ -n "$TARGET" ]] || fail "Usage: sudo bash ndago-quick-build.sh /dev/sdX"
[[ -b "$TARGET" ]] || fail "Not a block device: $TARGET  (run: lsblk)"

# ── Safety guards ──────────────────────────────────────────────────────────────
[[ "$TARGET" == *nvme* ]] && fail "SAFETY ABORT: NVMe drives not supported. Use /dev/sdX."
ROOT_DEV="$(lsblk -no PKNAME "$(findmnt -n -o SOURCE /)" 2>/dev/null | head -1 || true)"
[[ -n "$ROOT_DEV" && "/dev/$ROOT_DEV" == "$TARGET" ]] && fail "SAFETY ABORT: $TARGET is your system drive!"
DEV_NAME="$(basename "$TARGET")"
IS_REMOVABLE="$(cat /sys/block/$DEV_NAME/removable 2>/dev/null || echo 0)"
if [[ "$IS_REMOVABLE" != "1" ]]; then
    warn "$TARGET is not marked as removable. Verify with lsblk."
    read -r -p "Type YES to continue: " C
    [[ "$C" == "YES" ]] || fail "Aborted."
fi

# ── Step 1: Prerequisites ──────────────────────────────────────────────────────
step 1 "Checking prerequisites..."
for cmd in curl wget dd lsblk sfdisk mkfs.ext4; do
    if ! command -v "$cmd" &>/dev/null; then
        log "Installing $cmd..."
        apt-get install -y --no-install-recommends \
            "${cmd/mkfs.ext4/e2fsprogs}" &>/dev/null || fail "$cmd not found and could not be installed."
    fi
    ok "$cmd"
done
ok "All prerequisites satisfied"

# ── Step 2: Download / verify ISO ─────────────────────────────────────────────
step 2 "Checking Debian 13 live ISO..."
if [[ -f "$ISO_PATH" ]]; then
    CACHED_SIZE=$(stat -c%s "$ISO_PATH" 2>/dev/null || echo 0)
    if [[ "$CACHED_SIZE" -lt "$ISO_MIN_BYTES" ]]; then
        warn "Cached ISO is corrupt (${CACHED_SIZE} bytes) — deleting..."
        rm -f "$ISO_PATH"
    else
        ok "ISO cached: $(du -h "$ISO_PATH" | cut -f1)"
    fi
fi
if [[ ! -f "$ISO_PATH" ]]; then
    log "Downloading Debian 13.4.0 live standard ISO (~1.9GB)..."
    wget --show-progress --no-continue -O "$ISO_PATH" "$ISO_URL" \
        || { rm -f "$ISO_PATH"; fail "Download failed. Check internet connection."; }
fi
ISO_SIZE=$(stat -c%s "$ISO_PATH" 2>/dev/null || echo 0)
[[ "$ISO_SIZE" -lt "$ISO_MIN_BYTES" ]] && { rm -f "$ISO_PATH"; fail "ISO incomplete (${ISO_SIZE} bytes). Re-run."; }
ok "ISO verified: $(du -h "$ISO_PATH" | cut -f1)"

# ── Step 3: Flash ISO to USB ──────────────────────────────────────────────────
step 3 "Flashing ISO to $TARGET..."
echo ""
warn "ALL DATA ON $TARGET WILL BE PERMANENTLY ERASED."
lsblk "$TARGET"
echo ""
read -r -p "Type YES to flash: " CONFIRM
[[ "$CONFIRM" == "YES" ]] || fail "Aborted by user."

# Unmount all partitions first
for part in "${TARGET}"?* "${TARGET}"p?*; do
    [[ -b "$part" ]] && umount "$part" 2>/dev/null || true
done

log "Writing ISO... (this takes 3-10 min depending on USB speed)"
dd if="$ISO_PATH" of="$TARGET" bs=4M status=progress conv=fsync oflag=direct
sync
ok "ISO flashed: $(du -h "$ISO_PATH" | cut -f1) → $TARGET"

# ── Step 4: Create writable ext4 data partition in free space ─────────────────
step 4 "Creating NDAGOTECH ext4 data partition..."
sleep 2

# Calculate start sector: ISO bytes ÷ 512 bytes per sector, aligned to 2048-sector (1MiB) boundary
ISO_SECTORS=$(( ISO_SIZE / 512 ))
# Align up to nearest 2048-sector boundary (1 MiB)
ALIGN=2048
START_SECTOR=$(( ( (ISO_SECTORS + ALIGN - 1) / ALIGN ) * ALIGN ))
USB_SECTORS=$(cat /sys/block/${DEV_NAME}/size 2>/dev/null || echo 0)
FREE_MiB=$(( (USB_SECTORS - START_SECTOR) / 2048 ))

log "USB: ${USB_SECTORS} sectors — Data partition starts at sector ${START_SECTOR} — Free: ${FREE_MiB} MiB"

if [[ "$FREE_MiB" -lt 500 ]]; then
    fail "Not enough free space after ISO (${FREE_MiB} MiB). Use a larger USB drive (8GB+)."
fi

# Use sfdisk to append new partition — works correctly with ISO9660 block size mismatch
log "Creating ext4 data partition with sfdisk (start=${START_SECTOR}, end=default)..."
echo "${START_SECTOR},,L" | sfdisk --append --no-reread "$TARGET" 2>/dev/null \
    || echo "${START_SECTOR},,83" | sfdisk --append "$TARGET" 2>/dev/null \
    || fail "sfdisk failed. Run: lsblk $TARGET and check partition table."

# Force kernel to re-read partition table
partprobe "$TARGET" 2>/dev/null || true
sleep 3

# Find the new partition — it will be the last one on the device
DATA_PART=""
for part in "${TARGET}3" "${TARGET}4" "${TARGET}p3" "${TARGET}p4"; do
    [[ -b "$part" ]] && DATA_PART="$part"
done
# Final fallback: last entry from lsblk
if [[ -z "$DATA_PART" ]]; then
    LAST=$(lsblk -lno NAME "$TARGET" | grep -v "^$(basename "$TARGET")$" | tail -1)
    [[ -n "$LAST" ]] && DATA_PART="/dev/$LAST"
fi
[[ -b "$DATA_PART" ]] || fail "New partition not found after sfdisk. Run: lsblk $TARGET"

log "Formatting $DATA_PART as ext4..."
mkfs.ext4 -L "ndago-data" -F "$DATA_PART" || fail "mkfs.ext4 failed on $DATA_PART"
ok "Data partition ready: $DATA_PART ($(lsblk -no SIZE "$DATA_PART"))"

# ── Step 5: Mount ext4 partition and create directory structure ───────────────
step 5 "Mounting NDAGOTECH data partition..."
mkdir -p "$DATA_MOUNT"
mount "$DATA_PART" "$DATA_MOUNT"
mkdir -p "$DATA_MOUNT/opt/ndago/bin" \
         "$DATA_MOUNT/opt/ndago/models" \
         "$DATA_MOUNT/etc/ndago"
ok "Mounted $DATA_PART at $DATA_MOUNT (writable ext4)"

# ── Step 6: Stage all NDAGOTECH files ─────────────────────────────────────────
step 6 "Staging NDAGOTECH runtime and model..."

# ndago-runtime binary
BINARY=""
for p in /opt/ndago/bin/ndago-runtime /usr/local/bin/ndago-runtime; do
    [[ -x "$p" ]] && BINARY="$p" && break
done
if [[ -n "$BINARY" ]]; then
    install -m 755 "$BINARY" "$DATA_MOUNT/opt/ndago/bin/ndago-runtime"
    ok "ndago-runtime: $(du -h "$DATA_MOUNT/opt/ndago/bin/ndago-runtime" | cut -f1)"
else
    warn "ndago-runtime not found locally. Build it with: cargo build --release"
fi

# llama-cli
if [[ -f /opt/ndago/bin/llama-cli ]]; then
    install -m 755 /opt/ndago/bin/llama-cli "$DATA_MOUNT/opt/ndago/bin/llama-cli"
    find /opt/ndago/bin -name "*.so*" -exec cp {} "$DATA_MOUNT/opt/ndago/bin/" \; 2>/dev/null || true
    ok "llama-cli: $(du -h "$DATA_MOUNT/opt/ndago/bin/llama-cli" | cut -f1)"
else
    warn "llama-cli not found — download it with scripts/download-model.sh"
fi

# Phi-3-Mini model with live progress
MODEL_SRC="/opt/ndago/models/phi-3-mini.gguf"
MODEL_DST="$DATA_MOUNT/opt/ndago/models/phi-3-mini.gguf"
if [[ -f "$MODEL_DST" ]]; then
    ok "Model already on USB: $(du -h "$MODEL_DST" | cut -f1)"
elif [[ -f "$MODEL_SRC" ]]; then
    log "Copying model to USB (~5 min at USB write speed)..."
    cp --no-preserve=all "$MODEL_SRC" "$MODEL_DST" &
    CP_PID=$!
    while kill -0 $CP_PID 2>/dev/null; do
        COPIED=$(du -sh "$MODEL_DST" 2>/dev/null | cut -f1 || echo "0")
        echo -ne "\r   ${CYAN}[NDAGO]${NC} Copying: ${COPIED} / 2.3G..."
        sleep 2
    done
    echo ""
    wait $CP_PID
    ok "Model staged: $(du -h "$MODEL_DST" | cut -f1)"
else
    warn "Model not found at $MODEL_SRC. Run: sudo bash scripts/download-model.sh phi-3-mini"
fi

# ── Step 7: Write config, start script, eject ─────────────────────────────────
step 7 "Writing config and ejecting..."

cat > "$DATA_MOUNT/etc/ndago/config.toml" <<'CONFIG'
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

cat > "$DATA_MOUNT/opt/ndago/start.sh" <<'STARTSH'
#!/usr/bin/env bash
export LD_LIBRARY_PATH="/opt/ndago/bin:$LD_LIBRARY_PATH"
exec /opt/ndago/bin/ndago-runtime --config /etc/ndago/config.toml "$@"
STARTSH
chmod +x "$DATA_MOUNT/opt/ndago/start.sh"

# Final verification before eject
echo ""
log "=== Final file verification ==="
ls -lh "$DATA_MOUNT/opt/ndago/bin/ndago-runtime" 2>/dev/null && ok "ndago-runtime ✅" || warn "ndago-runtime MISSING"
ls -lh "$DATA_MOUNT/opt/ndago/bin/llama-cli"     2>/dev/null && ok "llama-cli ✅"     || warn "llama-cli MISSING"
ls -lh "$DATA_MOUNT/opt/ndago/models/phi-3-mini.gguf" 2>/dev/null && ok "phi-3-mini ✅"  || warn "model MISSING"
ls -lh "$DATA_MOUNT/etc/ndago/config.toml"       2>/dev/null && ok "config.toml ✅"   || warn "config MISSING"

sync
umount "$DATA_MOUNT"
ok "Data partition safely unmounted"

echo ""
ok "══════════════════════════════════════════════"
ok "  NDAGOTECH AGENTIC USB™ v1.5.0 READY!       "
ok "══════════════════════════════════════════════"
log "USB layout:"
lsblk "$TARGET"
log ""
log "Eject : eject $TARGET"
log "Boot  : Insert USB → reboot → press F12 → select USB"
log "API   : http://localhost:8420/api/health"
log "Model : phi-3-mini"