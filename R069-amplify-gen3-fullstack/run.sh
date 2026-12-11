#!/usr/bin/env bash
# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
# R069 New AWS Amplify: hosting, PostgreSQL database and sign-in. Two users, one notes table, each sees only theirs.
#
#   ./run.sh                 Local mode (default). Starts the Amplify local stack in Docker (gateway, Postgres,
#                            auth, Mailpit) and the notes app, then runs scripts/two-users.sh. No AWS account.
#   ./run.sh --emulator      Probes the amplifygen3 control plane on AWS Emulator (read and create calls) and
#                            writes out/emulator-support.md. No account.
#   ./run.sh --real-aws      Not run by this demo. Prints where the cloud deploy steps are (README "Cloud deploy").
#
# Options: --keep (leave the local stack running; stop it with ./teardown.sh), --config FILE, -h/--help
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
MODE=local; KEEP=0
while [[ $# -gt 0 ]]; do
  case "$1" in
    --local) MODE=local ;;
    --emulator) MODE=emulator ;;
    --real-aws) MODE=real ;;
    --keep) KEEP=1 ;;
    --config) export CONFIG_FILE="${2:?}"; shift ;;
    -h|--help) sed -n '4,12p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "Unknown option '$1'. Try --help." >&2; exit 1 ;;
  esac; shift
done
# shellcheck source=scripts/env.sh
source "$HERE/scripts/env.sh"

case "$MODE" in
  local)
    require_cmd docker aws node curl jq rsync
    aws amplifygen3 local help >/dev/null 2>&1 || die "This AWS CLI has no 'amplifygen3 local' command. Update AWS CLI v2."
    docker info >/dev/null 2>&1 || die "Docker is not running. Start Docker Desktop and retry."
    BEFORE="$(mktemp)"; RUN_OK=0; STOPPED=0
    # Every exit path (success, a failed step, Ctrl-C) records what appeared in Docker, so teardown --all can
    # remove it, and stops the stack unless --keep was given and the run passed.
    on_exit() {
      if [[ -n "$WORK" && -d "$WORK" ]]; then
        record_owned "$BEFORE" || true
        if [[ "$STOPPED" != "1" && ( "$KEEP" != "1" || "$RUN_OK" != "1" ) ]]; then
          ( cd "$WORK" && aws amplifygen3 local stop >/dev/null 2>&1 ) || true
        fi
      fi
      rm -f "$BEFORE"
    }
    trap on_exit EXIT
    trap 'exit 130' INT TERM
    docker_snapshot >"$BEFORE"   # ownership: only Docker objects that appear after this point are recorded as ours
    stage_project
    info "Staging the project in $WORK (outside the repo)"
    mkdir -p "$WORK/out"
    info "Starting the local stack and the notes app (the first run pulls about 1.5 GB of images)"
    ( cd "$WORK" && exec aws amplifygen3 local run ) >"$WORK/out/local-run.log" 2>&1 &
    LOCAL_PID=$!
    up=0
    for _ in $(seq 100); do
      record_owned "$BEFORE"   # each poll: the network and containers are recorded even if this script is killed
      ep="$(state endpoint)"
      if [[ -n "$ep" ]] && curl -s -o /dev/null --max-time 2 "$ep/auth/get-session" -H 'apikey: hpk_v1.local'; then up=1; break; fi   # gitleaks:allow (hpk_v1.local is the local stack's documented publishable key: public by design, valid only on localhost)
      if [[ -n "$LOCAL_PID" ]] && ! kill -0 "$LOCAL_PID" 2>/dev/null; then
        rc=0; wait "$LOCAL_PID" || rc=$?; LOCAL_PID=""
        if [[ "$rc" != "0" ]]; then warn "'aws amplifygen3 local run' exited with code $rc"; break; fi
      fi
      sleep 3
    done
    record_owned "$BEFORE"
    if [[ "$up" != "1" ]]; then
      tail -n 3 "$WORK/out/local-run.log" >&2 || true
      die "The local stack did not come up. Full log: $WORK/out/local-run.log. Then run ./teardown.sh."
    fi
    ( cd "$WORK" && aws amplifygen3 local migration list --output table ) || true
    "$HERE/scripts/two-users.sh"
    record_owned "$BEFORE"   # again: Mailpit or the volume may appear after the gateway answers
    log ""
    log "Notes app:      http://localhost:$(state frontend_port)"
    log "Local console:  $(state gui_url)"
    log "Mail (Mailpit): $(state mail_url)"
    RUN_OK=1
    if [[ "$KEEP" == "1" ]]; then
      log "The stack is still running (--keep). Stop and delete it with ./teardown.sh."
    else
      ( cd "$WORK" && aws amplifygen3 local stop >/dev/null ) || true
      STOPPED=1
      log "Stack stopped (data kept in its Docker volume). ./teardown.sh deletes it."
    fi
    ;;
  emulator) exec "$HERE/emulator-probe.sh" ;;
  real)
    log "Cloud deploy is not run by this demo: 'aws amplifygen3 create' activates the new Amplify in the account."
    log "Read 'Cloud deploy (next step, run it yourself in a demo account)' in README.md."
    ;;
esac
