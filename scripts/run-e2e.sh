#!/usr/bin/env bash
# E2E: API smoke + MVP closed-loop + desktop full UI (isolated sandbox).
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$root"

chmod +x scripts/e2e-sandbox-setup.sh
E2E_ROOT="$(./scripts/e2e-sandbox-setup.sh)"
# shellcheck disable=SC1091
source runs/verification/.e2e-env

sidecar_pid=""
tauri_pid=""
cleanup() {
  if [[ -n "${tauri_pid:-}" ]]; then
    kill -9 "$tauri_pid" 2>/dev/null || true
    tauri_pid=""
  fi
  if [[ -n "${sidecar_pid:-}" ]] && kill -0 "$sidecar_pid" 2>/dev/null; then
    kill "$sidecar_pid" 2>/dev/null || true
    wait "$sidecar_pid" 2>/dev/null || true
  fi
  if [[ -n "${E2E_ROOT:-}" && -d "${E2E_ROOT}" && ( "${E2E_ROOT}" == *"dora-e2e"* || "${E2E_ROOT}" == *"clutch-e2e"* ) ]]; then
    rm -rf "${E2E_ROOT}"
  fi
  rm -f /tmp/dora-tauri-playwright.sock 2>/dev/null || true
}
trap cleanup EXIT

require_ports_free() {
  for port in "$@"; do
    if lsof -ti "tcp:${port}" >/dev/null 2>&1; then
      echo "Port ${port} is already in use. Stop the existing service before running E2E." >&2
      return 1
    fi
  done
}

require_ports_free 8123 3000

mkdir -p runs/verification
log="runs/verification/$(date +%Y-%m-%d)-e2e-full.log"

# Playwright browsers (desktop E2E); API tests use Node WebSocket only.
(cd e2e && pnpm exec playwright install chromium)

wait_sidecar() {
  for _ in $(seq 1 60); do
    curl -sf http://127.0.0.1:8123/health >/dev/null && return 0
    sleep 0.5
  done
  echo "Sidecar health check failed" >&2
  return 1
}

wait_tauri_ready() {
  for _ in $(seq 1 180); do
    if curl -sf http://127.0.0.1:3000 >/dev/null 2>&1 \
      && curl -sf http://127.0.0.1:8123/health >/dev/null \
      && [[ -S /tmp/dora-tauri-playwright.sock ]]; then
      return 0
    fi
    sleep 1
  done
  echo "Tauri app + sidecar + playwright socket not ready" >&2
  return 1
}

{
  echo "=== API E2E ==="
  (cd services/orchestrator && env DORA_E2E_FAKE_LLM="${DORA_E2E_FAKE_LLM:-}" \
    DORA_STORAGE_DIR="${DORA_STORAGE_DIR:-}" \
    DORA_AGENTS_DIR="${DORA_AGENTS_DIR:-}" \
    DORA_E2E_SANDBOX="${DORA_E2E_SANDBOX:-}" \
    DORA_WORKSPACES_FILE="${DORA_WORKSPACES_FILE:-}" \
    DORA_RUN_HISTORY_DIR="${DORA_RUN_HISTORY_DIR:-}" \
    DORA_TOOLS_CONFIG="${DORA_TOOLS_CONFIG:-}" \
    DORA_MODELS_CONFIG="${DORA_MODELS_CONFIG:-}" \
    uv run uvicorn src.main:app --host 127.0.0.1 --port 8123) &
  sidecar_pid=$!
  wait_sidecar
  (cd e2e && env DORA_E2E_SANDBOX="${DORA_E2E_SANDBOX:-}" pnpm test:api)

  kill "$sidecar_pid" 2>/dev/null || true
  wait "$sidecar_pid" 2>/dev/null || true
  sidecar_pid=""
  sleep 2
  require_ports_free 8123 3000

  echo "=== Hybrid concurrent sessions API E2E (real PTY spawn) ==="
  (cd services/orchestrator && env DORA_E2E_FAKE_LLM="${DORA_E2E_FAKE_LLM:-}" \
    DORA_E2E_FAKE_HYBRID=1 \
    DORA_RUNTIME_MODE=hybrid \
    DORA_SHELL_MAX_SESSIONS=8 \
    DORA_STORAGE_DIR="${DORA_STORAGE_DIR:-}" \
    DORA_AGENTS_DIR="${DORA_AGENTS_DIR:-}" \
    DORA_E2E_SANDBOX="${DORA_E2E_SANDBOX:-}" \
    DORA_WORKSPACES_FILE="${DORA_WORKSPACES_FILE:-}" \
    DORA_RUN_HISTORY_DIR="${DORA_RUN_HISTORY_DIR:-}" \
    DORA_TOOLS_CONFIG="${DORA_TOOLS_CONFIG:-}" \
    DORA_MODELS_CONFIG="${DORA_MODELS_CONFIG:-}" \
    uv run uvicorn src.main:app --host 127.0.0.1 --port 8123) &
  sidecar_pid=$!
  wait_sidecar
  (cd e2e && env DORA_E2E_SANDBOX="${DORA_E2E_SANDBOX:-}" \
    DORA_RUNTIME_MODE=hybrid \
    DORA_E2E_FAKE_HYBRID=1 \
    pnpm test:hybrid-api)

  kill "$sidecar_pid" 2>/dev/null || true
  wait "$sidecar_pid" 2>/dev/null || true
  sidecar_pid=""
  sleep 2
  require_ports_free 8123 3000
  rm -f /tmp/dora-tauri-playwright.sock 2>/dev/null || true

  echo "=== Desktop E2E ==="
  set +e
  (cd apps/desktop && env DORA_E2E_SANDBOX="${DORA_E2E_SANDBOX:-}" \
    DORA_E2E_FAKE_LLM="${DORA_E2E_FAKE_LLM:-}" \
    DORA_WORKSPACES_FILE="${DORA_WORKSPACES_FILE:-}" \
    DORA_RUN_HISTORY_DIR="${DORA_RUN_HISTORY_DIR:-}" \
    DORA_TOOLS_CONFIG="${DORA_TOOLS_CONFIG:-}" \
    DORA_MODELS_CONFIG="${DORA_MODELS_CONFIG:-}" \
    pnpm tauri:e2e) &
  tauri_pid=$!
  disown "$tauri_pid" 2>/dev/null || true
  wait_tauri_ready
  desktop_status=0
  (cd e2e && env DORA_E2E_SANDBOX="${DORA_E2E_SANDBOX:-}" pnpm test:desktop) || desktop_status=$?
  if [[ -n "${tauri_pid:-}" ]] && kill -0 "$tauri_pid" 2>/dev/null; then
    kill "$tauri_pid" 2>/dev/null || true
    wait "$tauri_pid" 2>/dev/null || true
  fi
  tauri_pid=""
  rm -f /tmp/dora-tauri-playwright.sock 2>/dev/null || true
  if [[ "$desktop_status" -ne 0 ]]; then
    exit "$desktop_status"
  fi
  exit 0
} 2>&1 | tee "$root/$log"
exit "${PIPESTATUS[0]:-0}"
