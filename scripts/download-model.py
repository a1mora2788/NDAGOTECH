#!/usr/bin/env bash
# =============================================================================
# NDAGOTECH Model Downloader
# Downloads quantized GGUF models from Hugging Face to /opt/ndago/models/
# Usage: sudo bash scripts/download-model.sh phi-3-mini
#        sudo bash scripts/download-model.sh phi-3.5-mini
#        sudo bash scripts/download-model.sh llama-3.2-3b
# =============================================================================
set -euo pipefail

CYAN="\033[0;36m"; GREEN="\033[0;32m"; RED="\033[0;31m"; YELLOW="\033[1;33m"; BOLD="\033[1m"; NC="\033[0m"
log()  { echo -e "${CYAN}[NDAGO]${NC} $1"; }
ok()   { echo -e "${GREEN}[  OK ]${NC} $1"; }
warn() { echo -e "${YELLOW}[ WARN]${NC} $1"; }
fail() { echo -e "${RED}[ FAIL]${NC} $1"; exit 1; }

MODEL_DIR="/opt/ndago/models"
mkdir -p "$MODEL_DIR"

MODEL="${1:-phi-3-mini}"

case "$MODEL" in
  phi-3-mini)
    URL="https://huggingface.co/microsoft/Phi-3-mini-4k-instruct-gguf/resolve/main/Phi-3-mini-4k-instruct-q4.gguf"
    FILENAME="phi-3-mini.gguf"
    SIZE="~2.3 GB"
    ;;
  phi-3.5-mini)
    URL="https://huggingface.co/bartowski/Phi-3.5-mini-instruct-GGUF/resolve/main/Phi-3.5-mini-instruct-Q4_K_M.gguf"
    FILENAME="phi-3.5-mini.gguf"
    SIZE="~2.4 GB"
    ;;
  llama-3.2-3b)
    URL="https://huggingface.co/bartowski/Llama-3.2-3B-Instruct-GGUF/resolve/main/Llama-3.2-3B-Instruct-Q4_K_M.gguf"
    FILENAME="llama-3.2-3b.gguf"
    SIZE="~2.0 GB"
    ;;
  mistral-7b)
    URL="https://huggingface.co/TheBloke/Mistral-7B-Instruct-v0.2-GGUF/resolve/main/mistral-7b-instruct-v0.2.Q4_K_M.gguf"
    FILENAME="mistral-7b.gguf"
    SIZE="~4.4 GB"
    ;;
  *)
    fail "Unknown model: $MODEL\nSupported: phi-3-mini, phi-3.5-mini, llama-3.2-3b, mistral-7b"
    ;;
esac

DEST="$MODEL_DIR/$FILENAME"

if [[ -f "$DEST" ]]; then
    EXISTING="$(du -h "$DEST" | cut -f1)"
    ok "Model already exists: $DEST ($EXISTING)"
    echo ""
    log "To re-download, delete the file first: rm $DEST"
    exit 0
fi

log "Downloading model: $MODEL"
log "  Source : $URL"
log "  Dest   : $DEST"
log "  Size   : $SIZE"
log "  This may take 10-30 minutes depending on connection speed..."
echo ""

# Use wget with progress bar if available, otherwise curl
if command -v wget &>/dev/null; then
    wget --progress=bar:force:noscroll \
         --tries=3 \
         --continue \
         -O "$DEST.part" \
         "$URL"
elif command -v curl &>/dev/null; then
    curl -L \
         --retry 3 \
         --continue-at - \
         --progress-bar \
         -o "$DEST.part" \
         "$URL"
else
    fail "Neither wget nor curl found. Install one: apt-get install wget"
fi

# Rename .part to final filename (atomic)
mv "$DEST.part" "$DEST"

FINAL_SIZE="$(du -h "$DEST" | cut -f1)"
ok "Download complete: $DEST ($FINAL_SIZE)"

# Update config.toml to point to new model
CONFIG="/etc/ndago/config.toml"
if [[ -f "$CONFIG" ]]; then
    # Replace model path in config
    sed -i "s|^path = .*|path = \"$DEST\"|" "$CONFIG"
    ok "Updated $CONFIG to use new model"
fi

echo ""
log "Test inference (after installing llama-cpp-python):"
log "  python3 /opt/ndago/runtime/runtime.py --model $DEST"
log "  curl http://localhost:8420/api/health"
