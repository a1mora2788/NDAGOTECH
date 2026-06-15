#!/usr/bin/env bash
# =============================================================================
# NDAGOTECH AGENTIC USB™ — Model Downloader
# Usage: bash download-model.sh [model-name] [destination-dir]
# =============================================================================
set -euo pipefail
IFS=$'\n\t'

CYAN="\033[0;36m"; GREEN="\033[0;32m"; RED="\033[0;31m"; NC="\033[0m"
log()  { echo -e "${CYAN}[MODEL]${NC} $1"; }
ok()   { echo -e "${GREEN}[  OK ]${NC} $1"; }
fail() { echo -e "${RED}[FAIL]${NC} $1"; exit 1; }

MODEL_NAME="${1:-phi-3-mini}"
MODEL_DIR="${2:-${MODEL_DIR:-/opt/ndago/models}}"

# Create directory — escalate only if needed
if [[ ! -d "$MODEL_DIR" ]]; then
    if [[ $EUID -eq 0 ]]; then
        mkdir -p "$MODEL_DIR"
    else
        sudo mkdir -p "$MODEL_DIR"
        sudo chown "$USER:$USER" "$MODEL_DIR"
    fi
fi

declare -A MODELS
MODELS[phi-3-mini]="https://huggingface.co/microsoft/Phi-3-mini-4k-instruct-gguf/resolve/main/Phi-3-mini-4k-instruct-q4.gguf"
MODELS[tinyllama]="https://huggingface.co/TheBloke/TinyLlama-1.1B-Chat-v1.0-GGUF/resolve/main/tinyllama-1.1b-chat-v1.0.Q4_K_M.gguf"
MODELS[llama-3.2-1b]="https://huggingface.co/bartowski/Llama-3.2-1B-Instruct-GGUF/resolve/main/Llama-3.2-1B-Instruct-Q4_K_M.gguf"
MODELS[mistral-7b]="https://huggingface.co/TheBloke/Mistral-7B-Instruct-v0.2-GGUF/resolve/main/mistral-7b-instruct-v0.2.Q4_K_M.gguf"
MODELS[whisper-tiny]="https://huggingface.co/ggerganov/whisper.cpp/resolve/main/ggml-tiny.bin"

if [[ -z "${MODELS[$MODEL_NAME]+x}" ]]; then
    echo "Available models:"
    for key in "${!MODELS[@]}"; do echo "  - $key"; done
    fail "Unknown model: $MODEL_NAME"
fi

URL="${MODELS[$MODEL_NAME]}"
EXT="${URL##*.}"
FILENAME="${MODEL_NAME}.${EXT}"
DEST="${MODEL_DIR}/${FILENAME}"

if [[ -f "$DEST" ]]; then
    log "Model already exists: $DEST"
    ls -lh "$DEST"
    ok "Skipping download"
    exit 0
fi

log "Downloading $MODEL_NAME..."
log "URL: $URL"
log "Destination: $DEST"

wget --progress=bar:force:noscroll --continue -O "$DEST" "$URL" || \
    curl -L --progress-bar -C - -o "$DEST" "$URL" || \
    fail "Download failed"

SIZE=$(du -h "$DEST" | cut -f1)
ok "Downloaded $MODEL_NAME (${SIZE}) to $DEST"
