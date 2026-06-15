#!/usr/bin/env bash
# =============================================================================
# NDAGOTECH ndago-runtime installer
# Run this INSIDE the USB chroot (or on the booted USB system) to install
# the real Python runtime, SRG engine, and all dependencies.
# Usage (inside chroot):  bash install.sh
# Usage (on booted USB):  sudo bash install.sh
# =============================================================================
set -euo pipefail

GREEN="\033[0;32m"; CYAN="\033[0;36m"; NC="\033[0m"
ok()  { echo -e "${GREEN}[  OK ]${NC} $1"; }
log() { echo -e "${CYAN}[NDAGO]${NC} $1"; }

log "Installing NDAGOTECH ndago-runtime v1.1.0..."

# 1. Install system deps
apt-get update -qq
apt-get install -y --no-install-recommends \
    python3 python3-pip python3-venv \
    build-essential cmake git curl wget \
    --no-install-recommends
ok "System packages installed"

# 2. Create runtime directory
mkdir -p /opt/ndago/{bin,runtime,models,logs}
mkdir -p /etc/ndago
mkdir -p /var/log/ndago

# 3. Copy Python source files
cp srg_engine.py /opt/ndago/runtime/srg_engine.py
cp runtime.py    /opt/ndago/runtime/runtime.py
cp requirements.txt /opt/ndago/runtime/requirements.txt
ok "Source files copied to /opt/ndago/runtime/"

# 4. Create Python venv and install deps
log "Creating Python virtual environment..."
python3 -m venv /opt/ndago/venv
/opt/ndago/venv/bin/pip install --upgrade pip -q
log "Installing Python dependencies (fastapi, uvicorn, llama-cpp-python)..."
log "This may take 5-10 minutes — llama-cpp-python compiles from source..."
/opt/ndago/venv/bin/pip install -r /opt/ndago/runtime/requirements.txt
ok "Python dependencies installed"

# 5. Write config.toml
cat > /etc/ndago/config.toml << 'CONFIG'
[server]
bind = "0.0.0.0:8420"
workers = 1

[model]
path = "/opt/ndago/models/phi-3-mini.gguf"
context_size = 4096
gpu_layers = 0
n_threads = 4

[srg]
strategy = "top_k"
top_k = 2
threshold = 0.7

[auth]
enabled = false
CONFIG
ok "config.toml written to /etc/ndago/"

# 6. Write start wrapper
cat > /usr/local/bin/ndago-start.sh << 'STARTSH'
#!/usr/bin/env bash
export PYTHONPATH="/opt/ndago/runtime"
mkdir -p /var/log/ndago
echo "[$(date '+%Y-%m-%d %H:%M:%S')] ndago-runtime starting..." >> /var/log/ndago/startup.log
exec /opt/ndago/venv/bin/python3 /opt/ndago/runtime/runtime.py \
    --config /etc/ndago/config.toml \
    >> /var/log/ndago/runtime.log 2>&1
STARTSH
chmod +x /usr/local/bin/ndago-start.sh
ok "Start wrapper written"

# 7. Write systemd service
cat > /etc/systemd/system/ndago-runtime.service << 'SERVICE'
[Unit]
Description=NDAGOTECH AGENTIC USB AI Runtime
After=local-fs.target network.target
Wants=local-fs.target

[Service]
Type=simple
ExecStart=/usr/local/bin/ndago-start.sh
Restart=on-failure
RestartSec=10
WorkingDirectory=/opt/ndago/runtime
Environment=PYTHONPATH=/opt/ndago/runtime
StandardOutput=append:/var/log/ndago/runtime.log
StandardError=append:/var/log/ndago/runtime.log

[Install]
WantedBy=multi-user.target
SERVICE

systemctl daemon-reload 2>/dev/null || true
systemctl enable ndago-runtime.service 2>/dev/null || true
ok "systemd service installed and enabled"

# 8. Verify
echo ""
log "Verification:"
[[ -f /opt/ndago/runtime/srg_engine.py ]] && ok "srg_engine.py ✅" || echo "MISSING srg_engine.py"
[[ -f /opt/ndago/runtime/runtime.py    ]] && ok "runtime.py ✅"    || echo "MISSING runtime.py"
[[ -f /etc/ndago/config.toml           ]] && ok "config.toml ✅"   || echo "MISSING config.toml"
[[ -f /usr/local/bin/ndago-start.sh    ]] && ok "ndago-start.sh ✅" || echo "MISSING ndago-start.sh"
/opt/ndago/venv/bin/python3 -c "import fastapi, uvicorn, pydantic; print('Python deps ✅')" && ok "Python imports OK" || echo "Python deps MISSING"

echo ""
ok "══════════════════════════════════════════════"
ok "  ndago-runtime installed successfully!"
ok "  Test now: python3 /opt/ndago/runtime/runtime.py"
ok "  Then: curl http://localhost:8420/api/health"
ok "══════════════════════════════════════════════"
