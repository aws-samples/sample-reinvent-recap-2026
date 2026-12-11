#!/usr/bin/env bash
# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
# Probe the amplifygen3 control plane (service AmplifyGen3, API 2025-09-18) on AWS Emulator. No AWS account.
# Runs the same `aws amplifygen3` commands you would run against AWS, records what each returns, deletes the
# app, and writes out/emulator-support.md. HTTP 501 NotImplemented means "real AWS only" for that step.
#   ./emulator-probe.sh [--keep]     --keep leaves the Emulator running
set -euo pipefail
# shellcheck source=scripts/env.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/scripts/env.sh"
KEEP=0; [[ "${1:-}" == "--keep" ]] && KEEP=1
require_cmd docker aws jq
PORT="$(cfg_get emulator_port 9297)"
APP="r069-probe"
mkdir -p "$HERE/out"
PROBE_DIR="$(mktemp -d)"; trap 'rm -rf "$PROBE_DIR"' EXIT
REPORT="$HERE/out/emulator-support.md"

if ! emulator_healthy "$PORT"; then
  "$HERE/../_shared/emulator/start-emulator.sh" "$PORT"
  touch "$HERE/out/emulator-started"
fi
# shellcheck source=../_shared/emulator/emulator-env.sh
source "$HERE/../_shared/emulator/emulator-env.sh" "$PORT"
[[ "${AWS_ENDPOINT_URL:-}" == "https://127.0.0.1:$PORT" ]] || die "Not pointed at the Emulator; refusing to run."
export CI=true   # headless: commands never wait on a prompt

# A tiny prebuilt site for the deploy step
mkdir -p "$PROBE_DIR/site/dist"; echo '<h1>R069 probe</h1>' >"$PROBE_DIR/site/dist/index.html"

printf '# amplifygen3 on AWS Emulator (port %s)\n\n| Command | Result | Detail |\n|---|---|---|\n' "$PORT" >"$REPORT"
OKS=0; NOTIMPL=0; FAILS=0; LAST_RC=0
# step LABEL CMD... -> runs it in the probe dir, records ok / 501 / error.
# --endpoint-url goes on every call: it beats AWS_ENDPOINT_URL_AMPLIFYGEN3 and any profile setting, so no call can
# reach a real account even if one of those is set in your shell.
step() {
  local label="$1"; shift
  local out rc detail
  set +e; out="$(cd "$PROBE_DIR/site" && perl -e 'alarm 120; exec @ARGV' "$@" --endpoint-url "$AWS_ENDPOINT_URL" 2>&1)"; rc=$?; set -e
  LAST_RC=$rc
  detail="$(printf '%s' "$out" | tr '\n' ' ' | sed 's/|/\//g' | cut -c1-160)"
  if [[ $rc -eq 0 ]]; then
    OKS=$((OKS+1)); printf '| `%s` | OK | %s |\n' "$label" "$detail" >>"$REPORT"; ok "$label"
  elif printf '%s' "$out" | grep -q -E 'NotImplemented|\(501\)|"status": ?501'; then
    NOTIMPL=$((NOTIMPL+1)); printf '| `%s` | 501 (real AWS only) | %s |\n' "$label" "$detail" >>"$REPORT"; warn "$label: 501 NotImplemented"
  else
    FAILS=$((FAILS+1)); printf '| `%s` | error (exit %s) | %s |\n' "$label" "$rc" "$detail" >>"$REPORT"; warn "$label: exit $rc"
  fi
  printf '%s\n' "$out" | head -n 12 | sed 's/^/    /' >&2
}

info "Probing amplifygen3 on $AWS_ENDPOINT_URL"
step "app list"                          aws amplifygen3 app list
step "app create --name $APP"            aws amplifygen3 app create --name "$APP"
CREATED=0; [[ "$LAST_RC" -eq 0 ]] && CREATED=1   # ownership: delete only an app this run created
step "app get --app $APP"                aws amplifygen3 app get --app "$APP"
step "env list --app $APP"               aws amplifygen3 env list --app "$APP"
step "env get --app $APP -e preview"     aws amplifygen3 env get --app "$APP" --env preview
step "deploy --prebuilt dist"            aws amplifygen3 deploy --app "$APP" --prebuilt dist --yes
step "deployment list --app $APP"        aws amplifygen3 deployment list --app "$APP"
if [[ "$CREATED" == "1" ]]; then
  step "app delete --app $APP --yes"     aws amplifygen3 app delete --app "$APP" --yes
else
  warn "Not deleting $APP: this run did not create it."
fi
step "app list (after delete)"           aws amplifygen3 app list

printf '\nOK: %s  501: %s  other errors: %s\n' "$OKS" "$NOTIMPL" "$FAILS" >>"$REPORT"
info "Summary: OK $OKS, 501 $NOTIMPL, other errors $FAILS. Written to out/emulator-support.md"

leave_emulator_env
if [[ "$KEEP" != "1" && -f "$HERE/out/emulator-started" ]]; then
  "$HERE/../_shared/emulator/stop-emulator.sh" "$PORT" || true
  rm -f "$HERE/out/emulator-started"
fi
