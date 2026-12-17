#!/usr/bin/env bash
# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
# Offline checks: no Docker, no model calls.
#   tests/run-tests.sh [PYTHON]            (default: the demo's venv, else python3)
#   tests/run-tests.sh --docker [PYTHON]   also the live container isolation test (needs Docker and
#                                          the Emulator: ./run.sh --setup-only)
#   tests/run-tests.sh --lang typescript|rust [--docker]   the TypeScript or Rust agent's checks
#                                          instead (default: python)
# Script syntax, agent.py importing, and the safety property this demo depends on: the agent's
# shell never sees your real AWS credentials and always points at the Emulator. Every language's
# tests read tests/contract.json, so the three agents cannot drift apart.
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
LIVE=0; AGENT_LANG=python
while [[ $# -gt 0 ]]; do
  case "$1" in
    --docker) LIVE=1 ;;
    --lang) AGENT_LANG="${2:-}"; shift ;;
    *) break ;;
  esac; shift
done
case "$AGENT_LANG" in
  python|typescript|rust) ;;
  *) echo "Unknown --lang '$AGENT_LANG'. Use python, typescript or rust." >&2; exit 2 ;;
esac
PY="${1:-$HOME/.cache/sample-reinvent-recap-2026/r168-venv/bin/python}"
[[ -x "$PY" ]] || PY="$(command -v python3)"
FAILS=0
check() { local d="$1"; shift; if "$@" >/dev/null 2>&1; then printf 'ok    %s\n' "$d"; else printf 'FAIL  %s\n' "$d"; FAILS=$((FAILS + 1)); fi; }
in_dir() { local d="$1"; shift; (cd "$d" && "$@"); }
# live DESCRIPTION DIR COMMAND...: run a live isolation test with its output shown in full, the proof
# that the container keeps your files and environment out.
live() {
  local d="$1" dir="$2"; shift 2
  echo "live  $d:"
  if in_dir "$dir" "$@" | sed 's/^/      /'; [[ "${PIPESTATUS[0]}" == "0" ]]; then
    printf 'ok    live container isolation\n'
  else printf 'FAIL  live container isolation\n'; FAILS=$((FAILS + 1)); fi
}
SKIP_LIVE='skip  live container isolation (tests/run-tests.sh --docker, with Docker and the Emulator running)'
TS="$HERE/typescript"

for f in "$HERE"/*.sh "$HERE"/tests/*.sh; do check "bash -n $(basename "$f")" bash -n "$f"; done
if [[ "$AGENT_LANG" == typescript ]]; then
  check "typescript: npm run typecheck" in_dir "$TS" npm run typecheck
  check "typescript: npm test (contract, guard, fence, hook)" in_dir "$TS" npm test
  if [[ "$LIVE" == "1" ]]; then live "container isolation (Docker, TypeScript)" "$TS" node --import tsx test/isolation.ts
  else printf '%s\n' "$SKIP_LIVE"; fi
elif [[ "$AGENT_LANG" == rust ]]; then
  check "rust: cargo fmt --check" in_dir "$HERE/rust" cargo fmt --check
  check "rust: cargo clippy -D warnings" in_dir "$HERE/rust" cargo clippy --all-targets --locked -- -D warnings
  check "rust: cargo test (contract, guard, fence, hook)" in_dir "$HERE/rust" cargo test --locked
  if [[ "$LIVE" == "1" ]]; then live "container isolation (Docker, Rust)" "$HERE" cargo run --release --locked --quiet --manifest-path rust/Cargo.toml --bin r168-isolation
  else printf '%s\n' "$SKIP_LIVE"; fi
elif "$PY" -c 'import strands_harness' 2>/dev/null; then
  check "agent.py imports" "$PY" -c "import sys; sys.path.insert(0, '$HERE'); import agent"
  check "safety hook blocks escapes and allows normal commands" "$PY" "$HERE/tests/test_guard.py"
  check "agent shell: host variables removed, Emulator set" env AWS_PROFILE=prod AWS_ACCESS_KEY_ID=AKIAREAL AWS_SESSION_TOKEN=x OTHER_TOOL_TOKEN=x "$PY" "$HERE/tests/test_shell_env.py"
  check "agent file tools: paths outside the work directory refused" "$PY" "$HERE/tests/test_file_boundary.py"
  check "agent tools pinned: no subagent, web or programmatic tool" "$PY" "$HERE/tests/test_build_agent.py"
  check "container shell: mounts, flags, environment, file fence, Docker-down error" env AWS_PROFILE=prod "$PY" "$HERE/tests/test_container_shell.py"
  if [[ "$LIVE" == "1" ]]; then live "container isolation (Docker)" "$HERE" "$PY" "$HERE/tests/test_container_isolation.py"
  else printf '%s\n' "$SKIP_LIVE"; fi
else
  printf 'skip  agent checks (strands-harness not installed; run ./run.sh --setup-only first)\n'
fi
check "task.md uses the run id placeholder" grep -q '{RUN_ID}' "$HERE/task.md"

echo
if [[ "$FAILS" == "0" ]]; then echo "All checks passed."; else echo "$FAILS check(s) failed."; exit 1; fi
