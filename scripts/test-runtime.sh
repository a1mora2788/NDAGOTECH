#!/usr/bin/env bash
# =============================================================================
# NDAGOTECH AGENTIC USB™ — Runtime Test Suite
# Usage: bash scripts/test-runtime.sh [host:port]
# =============================================================================
set -euo pipefail
IFS=$'\n\t'

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"

CYAN="\033[0;36m"; GREEN="\033[0;32m"; RED="\033[0;31m"; YELLOW="\033[1;33m"; NC="\033[0m"
log()  { echo -e "${CYAN}[TEST ]${NC} $1"; }
ok()   { echo -e "${GREEN}[  OK ]${NC} $1"; }
fail() { echo -e "${RED}[ FAIL]${NC} $1"; }
warn() { echo -e "${YELLOW}[ WARN]${NC} $1"; }

HOST="${1:-localhost:8420}"
BASE="http://$HOST/api"
PASS=0; FAIL=0
RUNTIME_PID=""

check() {
    local name="$1" expected="$2" actual="$3"
    if echo "$actual" | grep -qi "$expected"; then
        ok "$name"
        ((PASS++)) || true
    else
        fail "$name"
        echo "     Expected pattern : $expected"
        echo "     Got              : ${actual:0:120}"
        ((FAIL++)) || true
    fi
}

# ── Auto-start runtime if not reachable ───────────────────────────────────────
runtime_up() { curl -sf --max-time 3 "$BASE/health" &>/dev/null; }

if ! runtime_up; then
    warn "Runtime not reachable — attempting to start..."

    if command -v systemctl &>/dev/null; then
        sudo systemctl start ndago-runtime 2>/dev/null || true
        sleep 2
    fi

    if ! runtime_up; then
        BINARY=""
        for p in \
            /opt/ndago/bin/ndago-runtime \
            /usr/local/bin/ndago-runtime \
            "$ROOT_DIR/ndago-runtime/target/release/ndago-runtime"; do
            [[ -x "$p" ]] && BINARY="$p" && break
        done

        if [[ -n "$BINARY" ]]; then
            log "Starting: $BINARY --bind $HOST"
            "$BINARY" --bind "$HOST" &
            RUNTIME_PID=$!
            trap '[[ -n "$RUNTIME_PID" ]] && kill "$RUNTIME_PID" 2>/dev/null || true' EXIT
            sleep 3
        fi
    fi
fi

if ! runtime_up; then
    fail "Cannot reach $BASE/health"
    echo ""
    echo "Start manually:"
    echo "  $ROOT_DIR/ndago-runtime/target/release/ndago-runtime --bind $HOST"
    exit 1
fi

log "Testing NDAGOTECH runtime at $BASE"
echo ""

# ── 1: Health ─────────────────────────────────────────────────────────────────
log "[1/5] Health check..."
R=$(curl -sf --max-time 5 "$BASE/health" || echo "ERROR")
check "GET /api/health returns ok/healthy" "ok\|healthy\|status" "$R"

# ── 2: Version ────────────────────────────────────────────────────────────────
log "[2/5] Version endpoint..."
R=$(curl -sf --max-time 5 "$BASE/version" 2>/dev/null || \
    curl -sf --max-time 5 "$BASE/info"    2>/dev/null || echo "ERROR")
check "GET /api/version returns version string" "ndago\|version\|1\." "$R"

# ── 3: Agent list ─────────────────────────────────────────────────────────────
log "[3/5] Agent list..."
R=$(curl -sf --max-time 5 "$BASE/agents" || echo "ERROR")
check "GET /api/agents returns JSON" "\[\|agents\|{" "$R"

# ── 4: Inference ──────────────────────────────────────────────────────────────
log "[4/5] Inference endpoint (may take up to 30s)..."
R=$(curl -sf --max-time 30 \
    -X POST "$BASE/infer" \
    -H "Content-Type: application/json" \
    -d '{"prompt":"Say hello in one word.","max_tokens":16}' \
    2>/dev/null || echo "ERROR")
check "POST /api/infer returns response" "response\|output\|text\|result\|hello\|Hello" "$R"

# ── 5: Telemetry ──────────────────────────────────────────────────────────────
log "[5/5] Telemetry endpoint..."
R=$(curl -sf --max-time 5 "$BASE/telemetry" || echo "ERROR")
check "GET /api/telemetry returns metrics" "cpu\|memory\|uptime\|usage" "$R"

# ── Summary ───────────────────────────────────────────────────────────────────
echo ""
echo "════════════════════════════════"
printf " Tests passed : %s\n" "$PASS"
printf " Tests failed : %s\n" "$FAIL"
echo "════════════════════════════════"
if [[ $FAIL -eq 0 ]]; then
    ok "All tests passed — runtime is healthy!"
else
    warn "$FAIL test(s) failed — check: journalctl -u ndago-runtime -n 50"
fi
exit $FAIL
