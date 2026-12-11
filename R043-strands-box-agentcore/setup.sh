#!/usr/bin/env bash
# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
# Get everything the demo needs, outside the repo (in work_dir, default ~/.cache/sample-reinvent-recap-2026/r043).
#
#   ./setup.sh               all modes: checks, AgentCore CLI, Box, Box Core for Linux, the AgentCore project
#   ./setup.sh --local-only  only what ./run.sh --local needs: Docker and Box Core for Linux ARM64
#
# Safe to run again: each step is skipped when it is already done.
set -euo pipefail
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib.sh"

LOCAL_ONLY=0
case "${1:-}" in
  --local-only) LOCAL_ONLY=1 ;;
  -h|--help) sed -n '4,9p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; exit 0 ;;
  "") ;;
  *) die "Unknown option '$1'. Try --help." ;;
esac

# ---------------------------------------------------------------- machine
ARCH="$(uname -sm)"
case "$ARCH" in
  "Darwin arm64"|"Linux aarch64") ok "Machine: $ARCH" ;;
  *) die "Strands Box projects need an Apple silicon Mac or a Linux ARM64 machine (this is $ARCH)." ;;
esac
mkdir -p "$WORK"
if ! work_is_ours && [[ -n "$(ls -A "$WORK")" ]]; then
  die "work_dir $WORK is not empty and was not made by this demo. Choose an empty folder (work_dir in config.yaml)."
fi
[[ -f "$WORK_MARKER" ]] || printf 'Made by R043 setup.sh. ./teardown.sh --purge deletes inside this folder.\n' >"$WORK_MARKER"

# ---------------------------------------------------------------- Docker + Box Core for Linux (for --local, and agentcore dev)
require_cmd python3
if command -v docker >/dev/null 2>&1 && with_timeout 20 docker info >/dev/null 2>&1; then
  ok "Docker is running"
else
  warn "Docker is not running (or not answering). ./run.sh --local and --dev need it; --real-aws does not."
fi
if [[ -x "$BOX_LINUX/box" ]]; then
  ok "Box Core $BOX_VERSION for Linux ARM64 is in $BOX_LINUX"
else
  info "Downloading Box Core $BOX_VERSION for Linux ARM64 (checksum verified)"
  python3 "$HERE/local/fetch_release.py" "$BOX_VERSION" "box-$BOX_VERSION-linux-arm64.tar.gz" "$BOX_LINUX" >&2
fi
[[ "$LOCAL_ONLY" == "1" ]] && { ok "Ready for ./run.sh --local"; exit 0; }

# ---------------------------------------------------------------- Node, uv, git
require_cmd node npm uv git
node -e 'const [a,b]=process.versions.node.split(".").map(Number); process.exit(a>20||(a==20&&b>=12)?0:1)' \
  || die "The AgentCore CLI needs Node.js 20.12 or later (found $(node --version))."
node -e 'process.exit(Number(process.versions.node.split(".")[0]) >= 22 ? 0 : 1)' \
  || warn "Node $(node --version) is past end of life (Node 20 ended 2026-04-30). Use Node 22 or 24."
ok "Node $(node --version), $(uv --version)"

# ---------------------------------------------------------------- AgentCore CLI (pinned with a lockfile, in work_dir)
# agentcore-cli/package-lock.json fixes the version and integrity hash of the CLI and of every package it
# pulls in, so `npm ci` installs the same tree each time. Install scripts are not run (only protobufjs has one).
CLI_SRC="$HERE/agentcore-cli"
LOCK_VERSION="$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["packages"]["node_modules/@aws/agentcore"]["version"])' "$CLI_SRC/package-lock.json")"
[[ "$LOCK_VERSION" == "$CLI_VERSION" ]] \
  || die "agentcore_cli_version is $CLI_VERSION but agentcore-cli/package-lock.json pins $LOCK_VERSION. Regenerate the lockfile for the version you want (see README) or use $LOCK_VERSION."
if [[ "$(agentcore --version 2>/dev/null | head -n 1)" != "$CLI_VERSION" ]] || ! cmp -s "$CLI_SRC/package-lock.json" "$WORK/agentcore-cli/package-lock.json"; then
  info "Installing the AgentCore CLI $CLI_VERSION from the committed lockfile into $WORK/agentcore-cli"
  mkdir -p "$WORK/agentcore-cli"
  cp "$CLI_SRC/package.json" "$CLI_SRC/package-lock.json" "$WORK/agentcore-cli/"
  npm ci --silent --no-fund --no-audit --ignore-scripts --prefix "$WORK/agentcore-cli" >&2
fi
ok "AgentCore CLI $(agentcore --version 2>/dev/null | head -n 1)"

# ---------------------------------------------------------------- Box CLI (the AgentCore CLI reads the Box profile with it)
if ! command -v box >/dev/null 2>&1; then
  info "Installing Box with its official installer (into ~/.strands/box and ~/.local/bin; shell files untouched)"
  # Pinned to the release tag and checked against a SHA-256 kept in this repo, so a change on main cannot run here.
  # The installer then downloads the Box CLI for BOX_VERSION and checks it (on macOS also its Apple signature).
  BOX_INSTALLER_SHA256="344d82f240283b86e81fc2811662641b9c2d1b33a7c7b5aa15911351f6c3c4c2"   # install.sh at v0.4.0, read 2026-12-09  # pragma: allowlist secret
  python3 - "$WORK/box-install.sh" "$BOX_VERSION" "$BOX_INSTALLER_SHA256" <<'PY'
import hashlib, re, sys, urllib.request
path, tag, want = sys.argv[1:]
if not re.fullmatch(r"v[0-9]+\.[0-9]+\.[0-9]+", tag):
    sys.exit(f"box_version '{tag}' is not a release tag like v0.4.0")
url = f"https://raw.githubusercontent.com/strands-agents/box/{tag}/install.sh"
data = urllib.request.urlopen(url, timeout=60).read()  # nosec B310 - fixed https host, tag checked above
if hashlib.sha256(data).hexdigest() != want:
    sys.exit(f"install.sh at {tag} does not match the SHA-256 pinned in setup.sh; not running it")
with open(path, "wb") as f:
    f.write(data)
PY
  BOX_VERSION="$BOX_VERSION" BOX_NO_MODIFY_PATH=1 sh "$WORK/box-install.sh" >&2
fi
ok "$(box --version 2>/dev/null | head -n 1)"
if [[ "$TELEMETRY_OFF" == "true" ]]; then
  box telemetry off >/dev/null 2>&1 || warn "Could not turn Box telemetry off; run: box telemetry off"
  agentcore config telemetry.enabled false >/dev/null 2>&1 || warn "Could not turn AgentCore CLI telemetry off; run: agentcore config telemetry.enabled false"
fi

# ---------------------------------------------------------------- the AgentCore project
if [[ -f "$PROJ_DIR/agentcore/agentcore.json" ]]; then
  ok "Project $PROJ_DIR exists"
else
  aws_env
  info "Creating the AgentCore project $PROJECT (template agent-python-strands-box-container, Region $REGION)"
  mkdir -p "$WORK/project"
  (cd "$WORK/project" && agentcore create --name "$PROJECT" --template agent-python-strands-box-container --region "$REGION" >&2)
  python3 "$HERE/patches/apply.py" "$PROJ_DIR" tool
  python3 "$HERE/patches/apply.py" "$PROJ_DIR" settings
  ok "Added the fetch_site tool, tagged resources demo=reinvent-2026-recap, gateway application logs off"
fi
python3 "$HERE/patches/apply.py" "$PROJ_DIR" status | sed 's/^/  /' >&2
ok "Setup complete."
