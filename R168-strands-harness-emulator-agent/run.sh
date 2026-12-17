#!/usr/bin/env bash
# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
# R168 Strands harness: an assembled agent that builds AWS resources, on AWS Emulator.
#
#   ./run.sh                  start the Emulator, run the agent on task.md, verify what it built
#   ./run.sh --keep           leave the Emulator running afterwards (inspect with verify.sh)
#   ./run.sh --setup-only     only prepare the chosen language and start the Emulator
#   ./run.sh --lang rust      run the TypeScript or Rust agent instead (python, typescript, rust)
#   ./run.sh --task task-escape.md   ask the agent to reach your real account; the hook and the container stop it
#   ./run.sh --unsafe-host-shell     run the agent's shell on this machine instead of in a container (python only)
#
# Options: --lang python|typescript|rust (default python), --config FILE, --profile NAME,
#          --region NAME, --model MODEL, -h/--help
#
# The model runs on Amazon Bedrock with your normal AWS sign-in. Everything the agent DOES (its
# shell, its AWS CLI calls) runs in a Docker container and goes to the local Emulator; see agent.py.
# All three agents start the same container; tests/contract.json holds what they must agree on.
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SHARED="$HERE/../_shared"
# shellcheck source=../_shared/lib/common.sh
source "$SHARED/lib/common.sh"

AGENT_LANG=python; KEEP=0; SETUP_ONLY=0; UNSAFE_FLAG=(); TASK="$HERE/task.md"; CONFIG_FILE=""; PROFILE_FLAG=""; REGION_FLAG=""; MODEL_FLAG=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    --keep) KEEP=1 ;;
    --lang) AGENT_LANG="${2:?}"; shift ;;
    --setup-only) SETUP_ONLY=1; KEEP=1 ;;
    --config) CONFIG_FILE="${2:?}"; shift ;;
    --profile) PROFILE_FLAG="${2:?}"; shift ;;
    --region) REGION_FLAG="${2:?}"; shift ;;
    --model) MODEL_FLAG="${2:?}"; shift ;;
    --unsafe-host-shell) UNSAFE_FLAG=(--unsafe-host-shell) ;;
    --task) TASK="${2:?}"; [[ "$TASK" == /* ]] || TASK="$HERE/$TASK"; shift ;;
    -h|--help) sed -n '4,18p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) die "Unknown option '$1'. Try --help." ;;
  esac; shift
done
case "$AGENT_LANG" in
  python|typescript|rust) ;;
  *) die "Unknown --lang '$AGENT_LANG'. Use python, typescript or rust. Try --help." ;;
esac
if [[ "$AGENT_LANG" != python && ${#UNSAFE_FLAG[@]} -gt 0 ]]; then
  printf '\033[1;31mERROR\033[0m %s\n' "--unsafe-host-shell exists only for the Python agent. The $AGENT_LANG agent always runs its shell in a container." >&2
  exit 2
fi
if [[ -z "$CONFIG_FILE" && -f "$HERE/config.yaml" ]]; then CONFIG_FILE="$HERE/config.yaml"; fi
export CONFIG_FILE
PORT="$(cfg_get emulator_port 9297)"
MODEL="${MODEL_FLAG:-$(cfg_get model bedrock/global.anthropic.claude-sonnet-5-5)}"
PROFILE="${PROFILE_FLAG:-$(cfg_get profile "")}"
REGION="${REGION_FLAG:-$(cfg_get region us-west-2)}"
VENV="$(cfg_get venv "$HOME/.cache/sample-reinvent-recap-2026/r168-venv")"; VENV="${VENV/#\~/$HOME}"
require_cmd aws curl

# ---------------------------------------------------------------- the chosen language
find_python() {
  local c
  for c in python3.13 python3.12 python3.11 python3.10 python3 python; do
    if command -v "$c" >/dev/null 2>&1 && "$c" -c 'import sys; sys.exit(0 if sys.version_info >= (3, 10) else 1)' 2>/dev/null; then
      command -v "$c"; return 0
    fi
  done
  return 1
}
if [[ "$AGENT_LANG" == python ]] && { [[ ! -x "$VENV/bin/python" ]] || ! "$VENV/bin/python" -c 'import strands_harness' 2>/dev/null; }; then
  info "Creating the Python environment in $VENV (first run only)"
  mkdir -p "$(dirname "$VENV")"
  if PY="$(find_python)"; then
    "$PY" -m venv "$VENV"
  elif command -v uv >/dev/null 2>&1; then
    uv venv --python 3.12 "$VENV" >/dev/null
  else
    die "Python 3.10 or newer is required (the Strands harness needs it). Install it, or install uv."
  fi
  "$VENV/bin/python" -m pip install -q --upgrade pip >/dev/null 2>&1 || true
  "$VENV/bin/python" -m pip install -q -r "$HERE/requirements.txt"
fi
if [[ "$AGENT_LANG" == typescript ]]; then
  require_cmd node npm
  NODE_MAJOR="$(node -p 'process.versions.node.split(".")[0]')"
  [[ "$NODE_MAJOR" -ge 22 ]] || die "The TypeScript agent needs Node 22 or newer; this is Node $(node --version)."
  if [[ ! -d "$HERE/typescript/node_modules" ]]; then
    info "Installing the TypeScript agent's packages (first run only)"
    (cd "$HERE/typescript" && npm ci)
  fi
fi
if [[ "$AGENT_LANG" == rust ]]; then
  require_cmd cargo
  info "Building the Rust agent (the first build takes a few minutes)"
  cargo build --release --locked --manifest-path "$HERE/rust/Cargo.toml"
fi

# ---------------------------------------------------------------- model credentials (real AWS, Bedrock only)
leave_emulator_env
[[ -n "$PROFILE" ]] && export AWS_PROFILE="$PROFILE"
export AWS_REGION="$REGION" AWS_DEFAULT_REGION="$REGION"
if [[ "$MODEL" == bedrock/* && -z "${AWS_BEARER_TOKEN_BEDROCK:-}" ]]; then
  info "Checking your AWS sign-in for the model (Amazon Bedrock, $REGION)"
  IDENTITY="$(aws sts get-caller-identity --query Arn --output text 2>&1)" \
    || die "The agent's model runs on Amazon Bedrock and needs your AWS sign-in. Run 'aws sso login' (or set a profile) and retry.
$IDENTITY"
  log "  Model calls are signed as: $IDENTITY"
fi

# ---------------------------------------------------------------- Emulator
export EMULATOR_PORT="$PORT"
# The agent's shell container joins the Emulator container's network, so the Emulator runs in Docker.
if [[ ${#UNSAFE_FLAG[@]} -eq 0 ]]; then export EMULATOR_MODE="${EMULATOR_MODE:-docker}"; fi
STARTED=0; RUN_ID=""
cleanup() {
  # Each agent removes its own shell container; this catches Ctrl-C. docker rm -f is a no-op when it is gone.
  if [[ -n "$RUN_ID" ]] && command -v docker >/dev/null 2>&1; then docker rm -f "r168-shell-$RUN_ID" >/dev/null 2>&1 || true; fi
  if [[ "$STARTED" == "1" && "$KEEP" != "1" ]]; then info "Stopping the Emulator (everything the agent built disappears with it)"; "$SHARED/emulator/stop-emulator.sh" "$PORT" || true; fi
}
trap cleanup EXIT
if emulator_healthy "$PORT"; then info "Using the Emulator already running on port $PORT"; else "$SHARED/emulator/start-emulator.sh" "$PORT"; STARTED=1; fi
if [[ ${#UNSAFE_FLAG[@]} -eq 0 ]]; then
  SHELL_IMAGE="${R168_SHELL_IMAGE:-$(sed -n 's/^ *"shell_image_default": *"\([^"]*\)".*/\1/p' "$HERE/tests/contract.json")}"
  [[ -n "$SHELL_IMAGE" ]] || die "No shell_image_default in $HERE/tests/contract.json."
  if ! docker image inspect "$SHELL_IMAGE" >/dev/null 2>&1; then
    info "Pulling the agent's shell image $SHELL_IMAGE (first run only)"
    docker pull "$SHELL_IMAGE" >&2
  fi
fi
[[ "$SETUP_ONLY" == "1" ]] && { ok "Ready. Run ./run.sh to start the agent."; exit 0; }

# ---------------------------------------------------------------- the agent
RUN_ID="$(date +%m%d%H%M)$(printf '%04x' "$RANDOM")"
mkdir -p "$HERE/out"; rm -rf "$HERE/out/work"; mkdir -p "$HERE/out/work"
printf '%s\n' "$RUN_ID" >"$HERE/out/run-id.txt"
info "Running the agent (run $RUN_ID). Its task:"
sed "s/{RUN_ID}/$RUN_ID/g" "$TASK" | sed 's/^/    /' >&2
log ""
AGENT_ARGS=(--task "$TASK" --run-id "$RUN_ID" --model "$MODEL" --port "$PORT" --workdir "$HERE/out/work")
case "$AGENT_LANG" in
  python) "$VENV/bin/python" "$HERE/agent.py" "${AGENT_ARGS[@]}" ${UNSAFE_FLAG[@]+"${UNSAFE_FLAG[@]}"} ;;
  typescript) (cd "$HERE/typescript" && node --import tsx src/agent.ts "${AGENT_ARGS[@]}") ;;
  rust) cargo run --release --locked --quiet --manifest-path "$HERE/rust/Cargo.toml" --bin r168-agent -- "${AGENT_ARGS[@]}" ;;
esac

if [[ "$(basename "$TASK")" == "task.md" ]]; then
  log ""
  info "Checking what the agent built, independently of the agent"
  "$HERE/verify.sh" "$RUN_ID"
fi
if [[ "$KEEP" == "1" ]]; then log "The Emulator is still running (--keep). Inspect it, then ./teardown.sh."; fi
