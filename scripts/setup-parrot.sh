#!/usr/bin/env bash
# =============================================================================
# NDAGOTECH AGENTIC USB™ — Parrot OS Build Orchestrator
# Builds the complete bootable AGENTIC USB image
# Run as: sudo bash scripts/setup-parrot.sh
# =============================================================================
set -euo pipefail
IFS=$'\n\t'

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"

CYAN="\033[0;36m"; GREEN="\033[0;32m"; RED="\033[0;31m"; YELLOW="\033[1;33m"; NC="\033[0m"
log()  { echo -e "${CYAN}[NDAGO]${NC} $1"; }
ok()   { echo -e "${GREEN}[  OK ]${NC} $1"; }
warn() { echo -e "${YELLOW}[ WARN]${NC} $1"; }
fail() { echo -e "${RED}[ FAIL]${NC} $1"; exit 1; }
step() { echo -e "\n${CYAN}[NDAGO] Step $1/8: $2${NC}"; }

[[ $EUID -eq 0 ]] || fail "Run with sudo: sudo bash scripts/setup-parrot.sh"

# ── Step 1: Install system dependencies ───────────────────────────────────────
step 1 "Installing system dependencies..."
apt-get update -qq
apt-get install -y --no-install-recommends \
    build-essential curl wget git unzip \
    squashfs-tools xorriso grub-pc-bin grub-efi-amd64-bin \
    mtools dosfstools \
    debootstrap \
    ca-certificates libssl-dev pkg-config
ok "Dependencies installed"

# ── Step 2: Check Rust toolchain ──────────────────────────────────────────────
step 2 "Checking Rust toolchain..."
if ! command -v cargo &>/dev/null; then
    log "Installing Rust..."
    curl --proto '=https' --tlsv1.2 -sSf https://sh.rustup.rs | sh -s -- -y --profile minimal
    # shellcheck source=/dev/null
    source "$HOME/.cargo/env"
else
    ok "Rust already installed: $(cargo --version)"
fi

# ── Step 3: Build ndago-runtime ───────────────────────────────────────────────
step 3 "Building ndago-runtime..."
cd "$ROOT_DIR/ndago-runtime"
if [[ -f "target/release/ndago-runtime" ]]; then
    ok "Binary already built — skipping"
else
    cargo build --release
fi
ls -lh target/release/ndago-runtime
ok "Runtime built"
cd "$ROOT_DIR"

# ── Step 4: Install to system paths ───────────────────────────────────────────
step 4 "Installing runtime to system paths..."
mkdir -p /opt/ndago/bin /opt/ndago/models /etc/ndago
install -m 755 "$ROOT_DIR/ndago-runtime/target/release/ndago-runtime" /opt/ndago/bin/ndago-runtime
ln -sf /opt/ndago/bin/ndago-runtime /usr/local/bin/ndago-runtime
install -m 644 "$ROOT_DIR/firmware/overlay/etc/ndago/config.toml" /etc/ndago/config.toml
install -m 644 "$ROOT_DIR/firmware/overlay/etc/systemd/system/ndago-runtime.service" /etc/systemd/system/ndago-runtime.service
systemctl daemon-reload
ok "Runtime installed to /opt/ndago/bin/"

# ── Step 5: Install llama.cpp CLI ─────────────────────────────────────────────
step 5 "Checking llama.cpp CLI..."
if [[ -f /opt/ndago/bin/llama-cli ]]; then
    ok "llama-cli already installed"
else
    log "Downloading llama.cpp CLI..."
    LLAMA_TMP="$(mktemp -d)"
    LLAMA_URL="https://github.com/ggml-org/llama.cpp/releases/download/b5576/llama-b5576-bin-ubuntu-x64.zip"
    wget --show-progress -O "$LLAMA_TMP/llama-cli.zip" "$LLAMA_URL"
    unzip -q "$LLAMA_TMP/llama-cli.zip" -d "$LLAMA_TMP/extracted"
    LLAMA_BIN_DIR="$(find "$LLAMA_TMP/extracted" -type d -name "bin" | head -1)"
    [[ -n "$LLAMA_BIN_DIR" ]] || LLAMA_BIN_DIR="$LLAMA_TMP/extracted"
    install -m 755 "$LLAMA_BIN_DIR/llama-cli" /opt/ndago/bin/llama-cli
    find "$LLAMA_BIN_DIR" -name "*.so*" -exec cp -v {} /opt/ndago/bin/ \;
    ln -sf /opt/ndago/bin/llama-cli /usr/local/bin/llama-cli
    ldconfig
    rm -rf "$LLAMA_TMP"
    ok "llama-cli installed"
fi

# ── Step 6: Download Phi-3-Mini ────────────────────────────────────────────────
step 6 "Checking Phi-3-Mini model..."
bash "$SCRIPT_DIR/download-model.sh" phi-3-mini

# ── Step 7: Stage firmware overlay ────────────────────────────────────────────
step 7 "Staging firmware overlay..."
OVERLAY="$ROOT_DIR/firmware/overlay"
mkdir -p "$OVERLAY/opt/ndago/bin" "$OVERLAY/opt/ndago/models"

install -m 755 "$ROOT_DIR/ndago-runtime/target/release/ndago-runtime" \
    "$OVERLAY/opt/ndago/bin/ndago-runtime"

if [[ -f /opt/ndago/bin/llama-cli ]]; then
    install -m 755 /opt/ndago/bin/llama-cli "$OVERLAY/opt/ndago/bin/llama-cli"
    find /opt/ndago/bin -name "*.so*" -exec cp {} "$OVERLAY/opt/ndago/bin/" \;
fi

MODEL_SRC="/opt/ndago/models/phi-3-mini.gguf"
MODEL_DST="$OVERLAY/opt/ndago/models/phi-3-mini.gguf"
if [[ -f "$MODEL_SRC" && ! -f "$MODEL_DST" ]]; then
    log "Copying model into overlay (~2.3GB)..."
    cp "$MODEL_SRC" "$MODEL_DST"
elif [[ -f "$MODEL_DST" ]]; then
    ok "Model already staged in overlay"
fi
ok "Firmware overlay staged"

# ── Step 8: Build bootable ISO ────────────────────────────────────────────────
step 8 "Building bootable ISO..."
bash "$SCRIPT_DIR/build-usb-image.sh"

echo ""
ok "========================================"
ok "  NDAGOTECH AGENTIC USB™ BUILD COMPLETE "
ok "========================================"
echo ""
log "ISO: $ROOT_DIR/ndago-usb.iso"
log "Flash: sudo bash scripts/flash-usb.sh /dev/sdX"
log "Test:  bash scripts/test-runtime.sh"
