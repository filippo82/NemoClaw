#!/usr/bin/env bash
# SPDX-FileCopyrightText: Copyright (c) 2026 NVIDIA CORPORATION & AFFILIATES. All rights reserved.
# SPDX-License-Identifier: Apache-2.0

set -uo pipefail

section() { printf '\n=== %s ===\n' "$1"; }
pass() { echo "PASS: $1"; }
fail() {
  echo "FAIL: $1"
  exit 1
}
info() { echo "INFO: $1"; }

SANDBOX_NAME="${NEMOCLAW_SANDBOX_NAME:-e2e-test}"
API_PORT="8642"
REMOTE_HOST="${NEMOCLAW_E2E_REMOTE_HOST:-$(hostname -I 2>/dev/null | awk '{print $1}')}"
if [ -z "$REMOTE_HOST" ]; then
  REMOTE_HOST="$(hostname -f 2>/dev/null || hostname)"
fi

section "Preconditions"
info "Sandbox: ${SANDBOX_NAME}"
info "API port: ${API_PORT}"
info "Remote host candidate: ${REMOTE_HOST}"

if ! command -v nemoclaw >/dev/null 2>&1; then
  fail "nemoclaw CLI is not on PATH"
fi
if ! command -v openshell >/dev/null 2>&1; then
  fail "openshell CLI is not on PATH"
fi
pass "Required CLIs are available"

section "Restart API forward with explicit all-interface bind"
# The coverage guard mirrors the dashboard-remote-bind pattern: remote
# SSH-deployed hosts need an explicit operator-controlled way to bind the
# OpenAI-compatible API server forward (port 8642) on all interfaces.
# Without NEMOCLAW_API_BIND=0.0.0.0 the forward stays localhost-only.
openshell forward stop "${API_PORT}" >/dev/null 2>&1 || true
CONNECT_LOG="$(mktemp -t nemoclaw-api-remote-bind.XXXXXX.log)"
trap 'rm -f "${CONNECT_LOG}"' EXIT
if NEMOCLAW_API_BIND=0.0.0.0 nemoclaw "${SANDBOX_NAME}" connect >"${CONNECT_LOG}" 2>&1; then
  pass "nemoclaw connect completed with NEMOCLAW_API_BIND=0.0.0.0"
else
  cat "${CONNECT_LOG}"
  fail "nemoclaw connect failed with NEMOCLAW_API_BIND=0.0.0.0"
fi

section "Verify OpenShell forward bind"
FORWARD_LIST="$(openshell forward list 2>/dev/null || true)"
printf '%s\n' "${FORWARD_LIST}"
FORWARD_LINE="$(printf '%s\n' "${FORWARD_LIST}" | awk -v sandbox="${SANDBOX_NAME}" -v port="${API_PORT}" '$0 ~ sandbox && $0 ~ port {print; exit}')"
if [ -z "${FORWARD_LINE}" ]; then
  fail "No OpenShell forward found for ${SANDBOX_NAME} on ${API_PORT}"
fi
info "Matched forward: ${FORWARD_LINE}"

case "${FORWARD_LINE}" in
  *"0.0.0.0:${API_PORT}"* | *"*:""${API_PORT}"* | *"0.0.0.0 "*" ${API_PORT} "*)
    pass "API forward binds all interfaces for remote origin (${API_PORT})"
    ;;
  *"127.0.0.1:${API_PORT}"* | *"localhost:${API_PORT}"* | *"127.0.0.1 "*" ${API_PORT} "*)
    fail "API forward is still localhost-only; expected 0.0.0.0:${API_PORT}"
    ;;
  *)
    fail "Could not prove API forward uses 0.0.0.0:${API_PORT} from: ${FORWARD_LINE}"
    ;;
esac

section "Summary"
pass "Remote API bind guard completed"
