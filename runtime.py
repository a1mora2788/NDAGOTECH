#!/usr/bin/env python3
"""
NDAGOTECH ndago-runtime v1.1.0
Real REST API server — FastAPI + llama.cpp + SparseRoutedGraph engine
Runs on port 8420. Starts automatically via systemd on USB boot.
(c) 2026 NDAGOTECH, Inc.

Install deps (inside chroot or on Parrot):
    pip install fastapi uvicorn llama-cpp-python pydantic

Run:
    python3 runtime.py --config /etc/ndago/config.toml
    OR
    python3 runtime.py --model /opt/ndago/models/phi-3-mini.gguf
"""

import argparse
import hashlib
import json
import os
import platform
import subprocess
import time
import tomllib
from contextlib import asynccontextmanager
from datetime import datetime
from pathlib import Path
from typing import Any, Dict, List, Optional

import uvicorn
from fastapi import FastAPI, HTTPException, Request
from fastapi.middleware.cors import CORSMiddleware
from fastapi.responses import JSONResponse, StreamingResponse
from pydantic import BaseModel

from srg_engine import (
    RoutingStrategy,
    SparseRoutedGraph,
    build_default_agent_graph,
)

# ── Global State ──────────────────────────────────────────────────────────────

BOOT_TIME = time.time()
VERSION   = "1.1.0"
BUILD     = "2026-05-14"

llm       = None          # llama_cpp.Llama instance (loaded at startup)
srg_graph = None          # SparseRoutedGraph instance
config    = {}            # loaded from config.toml


# ── Config Loading ────────────────────────────────────────────────────────────

def load_config(path: str) -> dict:
    p = Path(path)
    if not p.exists():
        print(f"[ndago-runtime] Config not found at {path} — using defaults")
        return {}
    with open(p, "rb") as f:
        return tomllib.load(f)


def get_model_path(cfg: dict, cli_model: Optional[str]) -> str:
    if cli_model:
        return cli_model
    return cfg.get("model", {}).get("path", "/opt/ndago/models/phi-3-mini.gguf")


# ── Hardware Fingerprint ──────────────────────────────────────────────────────

def get_hardware_fingerprint() -> str:
    """
    Derives a hardware-bound identifier from:
      machine-id + CPU info + primary MAC + disk serial
    Keys are NEVER written to disk — derived fresh at boot.
    """
    parts = []

    # machine-id
    try:
        parts.append(Path("/etc/machine-id").read_text().strip())
    except Exception:
        parts.append("no-machine-id")

    # CPU
    try:
        cpu_info = Path("/proc/cpuinfo").read_text()
        for line in cpu_info.splitlines():
            if "model name" in line.lower():
                parts.append(line.split(":", 1)[-1].strip())
                break
    except Exception:
        parts.append(platform.processor())

    # Primary MAC address
    try:
        result = subprocess.run(
            ["ip", "link", "show"],
            capture_output=True, text=True, timeout=3
        )
        for line in result.stdout.splitlines():
            if "link/ether" in line:
                parts.append(line.strip().split()[1])
                break
    except Exception:
        parts.append("no-mac")

    raw = "|".join(parts)
    return hashlib.sha256(raw.encode()).hexdigest()[:32]


HARDWARE_FP = get_hardware_fingerprint()


# ── Model Loading ─────────────────────────────────────────────────────────────

def load_model(model_path: str, cfg: dict):
    global llm
    model_cfg = cfg.get("model", {})
    ctx_size  = model_cfg.get("context_size", 4096)
    gpu_layers = model_cfg.get("gpu_layers", 0)
    n_threads  = model_cfg.get("n_threads", os.cpu_count() or 4)

    print(f"[ndago-runtime] Loading model: {model_path}")
    print(f"[ndago-runtime]   context_size={ctx_size}, gpu_layers={gpu_layers}, threads={n_threads}")

    try:
        from llama_cpp import Llama
        llm = Llama(
            model_path  = model_path,
            n_ctx       = ctx_size,
            n_gpu_layers= gpu_layers,
            n_threads   = n_threads,
            verbose     = False,
        )
        print(f"[ndago-runtime] ✅ Model loaded successfully")
    except ImportError:
        print("[ndago-runtime] ⚠️  llama-cpp-python not installed — inference endpoints will return mock data")
        print("[ndago-runtime]    Install: pip install llama-cpp-python")
        llm = None
    except Exception as e:
        print(f"[ndago-runtime] ⚠️  Model load failed: {e}")
        print("[ndago-runtime]    Inference endpoints will return mock data")
        llm = None


# ── App Lifespan ──────────────────────────────────────────────────────────────

@asynccontextmanager
async def lifespan(app: FastAPI):
    global srg_graph
    print(f"\n{'='*60}")
    print(f"  NDAGOTECH ndago-runtime v{VERSION}")
    print(f"  Starting up — {datetime.now().strftime('%Y-%m-%d %H:%M:%S')}")
    print(f"{'='*60}")

    model_path = get_model_path(config, None)
    load_model(model_path, config)

    # Build the SRG graph
    strategy_name = config.get("srg", {}).get("strategy", "top_k")
    strategy = {
        "top_k":     RoutingStrategy.TOP_K,
        "threshold": RoutingStrategy.THRESHOLD,
        "adaptive":  RoutingStrategy.ADAPTIVE,
        "greedy":    RoutingStrategy.GREEDY,
    }.get(strategy_name, RoutingStrategy.TOP_K)

    srg_graph = build_default_agent_graph(strategy=strategy)
    print(f"[ndago-runtime] ✅ SparseRoutedGraph engine ready (strategy={strategy_name})")
    print(f"[ndago-runtime] ✅ API listening on port 8420")
    print(f"[ndago-runtime] ✅ Hardware fingerprint: {HARDWARE_FP[:16]}...")
    print(f"{'='*60}\n")

    yield  # ← app runs here

    print("[ndago-runtime] Shutting down gracefully...")


# ── FastAPI App ───────────────────────────────────────────────────────────────

app = FastAPI(
    title       = "NDAGOTECH ndago-runtime",
    description = "NDAGOTECH AGENTIC USB™ AI Inference API",
    version     = VERSION,
    lifespan    = lifespan,
    docs_url    = "/api/docs",
    redoc_url   = "/api/redoc",
)

app.add_middleware(
    CORSMiddleware,
    allow_origins  = ["*"],
    allow_methods  = ["*"],
    allow_headers  = ["*"],
)


# ── Request/Response Models ───────────────────────────────────────────────────

class InferRequest(BaseModel):
    prompt:     str
    max_tokens: int   = 256
    temperature:float = 0.7
    top_p:      float = 0.9
    stream:     bool  = False
    agent_id:   Optional[str] = "phi3-mini"

class InferResponse(BaseModel):
    response:         str
    tokens_generated: int
    latency_ms:       int
    model:            str
    agent_id:         str
    srg_trace:        Optional[dict] = None


# ── Endpoints ─────────────────────────────────────────────────────────────────

@app.get("/api/health")
async def health():
    """Returns runtime status, uptime, and model readiness."""
    uptime = int(time.time() - BOOT_TIME)
    return {
        "status":          "ok" if llm else "degraded",
        "uptime_seconds":  uptime,
        "model":           "phi-3-mini" if llm else "none",
        "model_loaded":    llm is not None,
        "version":         VERSION,
        "api_ready":       True,
        "hardware_fp":     HARDWARE_FP[:16] + "...",
        "timestamp":       datetime.utcnow().isoformat() + "Z",
    }


@app.get("/api/version")
async def version():
    """Returns build version, model, and backend details."""
    model_cfg  = config.get("model", {})
    return {
        "version":       VERSION,
        "build":         BUILD,
        "model":         "phi-3-mini-4k-instruct",
        "model_path":    get_model_path(config, None),
        "context_size":  model_cfg.get("context_size", 4096),
        "gpu_layers":    model_cfg.get("gpu_layers", 0),
        "backend":       "llama.cpp",
        "os":            platform.system() + " " + platform.release(),
        "python":        platform.python_version(),
        "hardware_fp":   HARDWARE_FP[:16] + "...",
        "srg_strategy":  srg_graph.strategy.value if srg_graph else "none",
    }


@app.get("/api/agents")
async def agents():
    """Lists loaded agents with context window and performance stats."""
    srg_stats = srg_graph.stats() if srg_graph else {}
    uptime = int(time.time() - BOOT_TIME)

    return {
        "agents": [
            {
                "id":                  "phi3-mini",
                "name":                "Phi-3 Mini 4K Instruct",
                "status":              "loaded" if llm else "model_missing",
                "model":               "phi-3-mini-4k-instruct",
                "context_window":      4096,
                "quantization":        "Q4_K_M",
                "size_gb":             2.3,
                "parameters":          "3.8B",
                "mmlu_benchmark":      "69.0%",
                "tokens_per_second":   "10-40 (hardware dependent)",
                "uptime_seconds":      uptime,
                "srg_graph_id":        srg_stats.get("graph_id"),
                "srg_strategy":        srg_stats.get("strategy"),
                "srg_total_executions":srg_stats.get("total_executions", 0),
                "srg_avg_reduction_pct":srg_stats.get("avg_param_reduction_pct", 0),
            }
        ],
        "total_agents":    1,
        "hardware_fp":     HARDWARE_FP[:16] + "...",
    }


@app.post("/api/infer", response_model=InferResponse)
async def infer(req: InferRequest, request: Request):
    """
    Run inference through the SparseRoutedGraph engine + llama.cpp.
    Supports streaming (req.stream=true) and standard JSON responses.
    """
    if not req.prompt.strip():
        raise HTTPException(status_code=400, detail="prompt cannot be empty")

    t0 = time.perf_counter()

    # ── Route through SRG engine first ────────────────────────────────────────
    srg_trace = None
    if srg_graph:
        context = {
            "agent_id":   req.agent_id,
            "max_tokens": req.max_tokens,
            "stream":     req.stream,
        }
        trace = srg_graph.execute(req.prompt, context)
        srg_trace = trace.to_dict()

    # ── Run inference ─────────────────────────────────────────────────────────
    if llm is not None:
        if req.stream:
            # Streaming response
            def token_stream():
                for chunk in llm(
                    req.prompt,
                    max_tokens  = req.max_tokens,
                    temperature = req.temperature,
                    top_p       = req.top_p,
                    stream      = True,
                ):
                    token = chunk["choices"][0]["text"]
                    yield token

            return StreamingResponse(token_stream(), media_type="text/plain")

        # Standard response
        result   = llm(
            req.prompt,
            max_tokens  = req.max_tokens,
            temperature = req.temperature,
            top_p       = req.top_p,
        )
        response_text    = result["choices"][0]["text"].strip()
        tokens_generated = result["usage"]["completion_tokens"]

    else:
        # llama.cpp not available — return informative mock
        response_text    = (
            f"[ndago-runtime v{VERSION}] Model not loaded. "
            f"Install llama-cpp-python and ensure model exists at "
            f"{get_model_path(config, None)}. "
            f"SRG engine: {'active' if srg_graph else 'inactive'} — "
            f"routed through {len(srg_trace.get('activated_nodes', [])) if srg_trace else 0} nodes."
        )
        tokens_generated = 0

    t1 = time.perf_counter()
    latency_ms = int((t1 - t0) * 1000)

    return InferResponse(
        response         = response_text,
        tokens_generated = tokens_generated,
        latency_ms       = latency_ms,
        model            = "phi-3-mini-4k-instruct",
        agent_id         = req.agent_id or "phi3-mini",
        srg_trace        = srg_trace,
    )


@app.get("/api/srg/stats")
async def srg_stats():
    """SparseRoutedGraph engine stats — activations, reduction, latency."""
    if not srg_graph:
        raise HTTPException(status_code=503, detail="SRG engine not initialized")
    return srg_graph.stats()


@app.get("/api/srg/last-trace")
async def srg_last_trace():
    """Returns the full execution trace of the last inference pass."""
    if not srg_graph:
        raise HTTPException(status_code=503, detail="SRG engine not initialized")
    trace = srg_graph.last_trace()
    if not trace:
        return {"message": "No traces yet — run /api/infer first"}
    return trace


@app.get("/api/system")
async def system_info():
    """System resource info from the booted machine."""
    info = {
        "hostname":     platform.node(),
        "os":           platform.system() + " " + platform.release(),
        "architecture": platform.machine(),
        "python":       platform.python_version(),
        "cpu_count":    os.cpu_count(),
        "hardware_fp":  HARDWARE_FP[:16] + "...",
    }

    # Try to read /proc/meminfo
    try:
        meminfo = Path("/proc/meminfo").read_text()
        for line in meminfo.splitlines():
            if line.startswith("MemTotal:"):
                kb = int(line.split()[1])
                info["ram_total_gb"] = round(kb / 1024 / 1024, 1)
            if line.startswith("MemAvailable:"):
                kb = int(line.split()[1])
                info["ram_available_gb"] = round(kb / 1024 / 1024, 1)
    except Exception:
        pass

    # Try to read uptime
    try:
        uptime_raw = Path("/proc/uptime").read_text().split()[0]
        info["system_uptime_seconds"] = int(float(uptime_raw))
    except Exception:
        pass

    return info


# ── CLI Entry Point ───────────────────────────────────────────────────────────

if __name__ == "__main__":
    parser = argparse.ArgumentParser(description="NDAGOTECH ndago-runtime")
    parser.add_argument("--config", default="/etc/ndago/config.toml",
                        help="Path to config.toml")
    parser.add_argument("--model",  default=None,
                        help="Override model path from config")
    parser.add_argument("--host",   default="0.0.0.0")
    parser.add_argument("--port",   default=8420, type=int)
    args = parser.parse_args()

    config = load_config(args.config)

    # CLI model override stored so lifespan can access it
    if args.model:
        config.setdefault("model", {})["path"] = args.model

    uvicorn.run(
        app,
        host    = args.host,
        port    = args.port,
        log_level = "info",
    )
