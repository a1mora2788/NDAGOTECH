# NDAGOTECH AGENTIC USB™ — Edge AI Runtime v1.0.1

## Overview

AGENTIC USB is a bootable USB drive that runs AI agents fully offline on any
x86_64 machine. Built on Debian 12 Bookworm with the ndago-runtime (Rust/Axum),
it provides a REST API for loading and running quantized LLM models via
llama.cpp.

**Key Features:**
- Zero-install: Boot from USB, runtime starts automatically
- Fully offline: No internet required after initial build
- Multi-agent: Load multiple AI agents simultaneously
- Secure: AES-256-GCM encryption, Argon2id hashing, JWT auth
- Fast: Rust-native with optimized GGUF inference

## System Requirements

### Build Machine
- Parrot Security OS 7 (or any Debian-based Linux)
- Architecture: x86_64
- CPU: 4+ cores recommended
- RAM: 12GB minimum
- Disk: 20GB free space

### USB Drive
- Capacity: 8GB minimum (16GB recommended)
- USB 3.0+ recommended for better boot/inference performance

### Target Machine
- Any x86_64 system with USB boot support
- 4GB+ RAM (8GB recommended for Mistral-7B)
- BIOS or UEFI with legacy boot support

## Quick Start

```bash
git clone https://github.com/ndagotech/agentic-usb
cd agentic-usb
bash scripts/setup-parrot.sh
```

This single command will:
1. Install all build dependencies
2. Install/update Rust toolchain
3. Build ndago-runtime from source
4. Download llama.cpp CLI
5. Download Phi-3-Mini model (2.3GB)
6. Build bootable Debian 12 live ISO
7. Output `/tmp/ndago-agentic-usb.iso`

## Build Time Estimates (Intel i7-1165G7)

| Step                        | Time       |
| --------------------------- | ---------- |
| apt install deps            | ~2 min     |
| cargo build --release       | ~5 min     |
| llama-cli download          | ~1 min     |
| Phi-3-Mini download (2.3GB) | ~5-15 min  |
| debootstrap                 | ~3 min     |
| mksquashfs                  | ~2 min     |
| xorriso ISO                 | ~1 min     |
| **Total**                   | **~20 min** |

## Flash to USB

```bash
sudo bash scripts/flash-usb.sh /dev/sdX
```

⚠️ Replace `/dev/sdX` with your actual USB device (check with `lsblk`)

## API Reference

| Method | Endpoint             | Description                            |
| ------ | -------------------- | -------------------------------------- |
| GET    | /api/health          | Health + uptime + enrollment status    |
| GET    | /api/agents          | List loaded agents                     |
| POST   | /api/agents          | Load agent (name, model, system_prompt)|
| GET    | /api/agents/:id      | Get agent details                      |
| DELETE | /api/agents/:id      | Unload agent                           |
| POST   | /api/agents/:id/infer| Run inference (prompt)                 |
| POST   | /api/agents/:id/start| Start a stopped agent                  |
| POST   | /api/agents/:id/stop | Stop a running agent                   |
| GET    | /api/models          | List available GGUF/ONNX models        |
| GET    | /api/telemetry       | CPU/memory/disk/uptime metrics         |
| GET    | /api/enrollment      | Device enrollment status               |

### Example: Load and Query an Agent

```bash
# Load an agent
curl -X POST http://localhost:8420/api/agents \
  -H "Content-Type: application/json" \
  -d '{"name": "assistant", "model": "phi-3-mini", "system_prompt": "You are helpful."}'

# Run inference (use the agent ID from the response)
curl -X POST http://localhost:8420/api/agents/<agent-id>/infer \
  -H "Content-Type: application/json" \
  -d '{"prompt": "Explain quantum computing in one paragraph."}'
```

## Available Models

| Model          | Size   | Use Case                    |
| -------------- | ------ | --------------------------- |
| phi-3-mini     | 2.3GB  | General assistant, fast     |
| tinyllama      | 0.7GB  | Ultra-fast, limited quality |
| llama-3.2-1b   | 0.8GB  | Balanced speed/quality      |
| mistral-7b     | 4.1GB  | High quality, needs 8GB RAM |
| whisper-tiny   | 75MB   | Speech-to-text              |

Download additional models:
```bash
bash scripts/download-model.sh mistral-7b
```

## Security

- **Encryption**: AES-256-GCM encrypted device keys
- **Password Hashing**: Argon2id (memory-hard)
- **Authentication**: JWT tokens (HS256, 24hr expiry)
- **Device Binding**: Hardware-bound SHA-256 fingerprinting
- **Systemd Hardening**:
  - NoNewPrivileges=yes
  - ProtectSystem=strict
  - ProtectHome=yes
  - CapabilityBoundingSet= (empty — no capabilities)
  - PrivateDevices=yes
  - ProtectKernelTunables=yes
  - LockPersonality=yes

## Project Structure

```
ndago-runtime/          Rust runtime (Axum web server)
├── Cargo.toml          Dependencies and build config
└── src/
    ├── main.rs         Entry point, CLI args, server setup
    ├── api.rs          REST API routes and handlers
    ├── models.rs       Data models and app state
    ├── inference.rs    LLM inference via llama.cpp
    ├── config.rs       TOML configuration loader
    ├── error.rs        Error types and HTTP responses
    ├── crypto.rs       AES-256-GCM, device fingerprint
    ├── auth.rs         Argon2id + JWT authentication
    ├── enrollment.rs   Auto-enrollment and registration
    ├── memory.rs       Inference event logging
    └── telemetry.rs    System metrics (CPU, RAM, disk)
firmware/               Systemd and device config
scripts/                Build, flash, test, and model tools
docs/                   Documentation
```

## License

Copyright © 2024-2026 NDAGOTECH. All rights reserved.
AGENTIC USB™ is a trademark of NDAGOTECH.
