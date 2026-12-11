#!/usr/bin/env bash
# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
# R043 Strands Box on AgentCore: the same request is blocked, then allowed by one policy line.
#
#   ./run.sh --local      (default) Box Core in a Docker container fetches api.github.com and
#                         example.com under a policy that allows only GitHub, then again with one
#                         more permit. No AWS, no model, $0.
#   ./run.sh --dev        the AgentCore CLI flow on your machine: agentcore dev runs the Strands
#                         agent in Box; it is denied GitHub, you allow it in the Box profile, it works.
#                         Model calls on Amazon Bedrock (a few cents).
#   ./run.sh --real-aws   deploy to AgentCore Runtime, ask for one allowed and one denied host, and
#                         read the deny record from the Runtime logs. Remove it with ./teardown.sh.
#   ./run.sh --logs       read the deployed Runtime's Box decisions again (last 30 minutes)
#
# Options: --yes (no confirmation before deploying), --config FILE, -h/--help
set -euo pipefail
MODE=local; YES=0
while [[ $# -gt 0 ]]; do
  case "$1" in
    --local) MODE=local ;;
    --dev) MODE=dev ;;
    --real-aws) MODE=real ;;
    --logs) MODE=logs ;;
    --emulator) MODE=emulator ;;
    --yes) YES=1 ;;
    --config) CONFIG_FILE="${2:?}"; export CONFIG_FILE; shift ;;
    -h|--help) sed -n '4,18p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) printf 'Unknown option %s. Try --help.\n' "$1" >&2; exit 2 ;;
  esac; shift
done
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib.sh"

PROMPT_GITHUB='Use the fetch_site tool with the site github and tell me exactly what it returned.'
PROMPT_BOTH='Use fetch_site with the site github and tell me what it returned. Then use fetch_site with the site example and tell me what happened.'
payload() { python3 -c 'import json,sys; print(json.dumps({"prompt": sys.argv[1]}))' "$1"; }

# ================================================================ --local: Box Core in Docker
# Box wants its state directory to be private (mode 0700, files it created), so /state is made
# inside the container and the decision log is copied to /out when the box exits.
LOCAL_CMD='mkdir -m 700 /state && mkdir -p /out && /opt/box/box run --config /demo/box.toml; rc=$?; f=$(find /state -name records.jsonl -path "*telemetry*" | head -n 1); [ -n "$f" ] && cp "$f" /out/records.jsonl; exit $rc'
run_local_round() {
  # run_local_round NAME EXTRA_POLICY_FILE...
  local name="$1"; shift
  # A fresh folder per run: Docker Desktop's file sharing can keep a stale view of a recreated one.
  local dir="$WORK/local-run/$RUN_STAMP-$name" f cname="r043-local-$name"
  mkdir -p "$dir/demo" "$dir/state"
  cp "$HERE/local/box.toml" "$HERE/local/policy.dw" "$HERE/local/fetch_sites.py" "$dir/demo/"
  for f in "$@"; do cat "$f" >>"$dir/demo/policy.dw"; done
  with_timeout 30 docker rm -f "$cname" >/dev/null 2>&1 || true
  # No bind mounts: Docker Desktop's file sharing can keep a stale view of folders that were deleted
  # and recreated. Copy Box Core and the demo in, run, copy the decision log out, remove the container.
  # The capabilities and unconfined profiles are the ones agentcore dev uses for its Box container.
  with_timeout 60 docker create --name "$cname" \
    --label "$CONTAINER_LABEL" \
    --cap-add SYS_ADMIN --security-opt seccomp=unconfined --security-opt apparmor=unconfined --security-opt systempaths=unconfined \
    --tmpfs /work "$LOCAL_IMAGE" sh -c "$LOCAL_CMD" >/dev/null || die "docker create failed"
  local rc=0
  with_timeout 120 docker cp "$BOX_LINUX" "$cname:/opt/box" >/dev/null 2>&1 \
    && with_timeout 60 docker cp "$dir/demo" "$cname:/demo" >/dev/null 2>&1 || rc=1
  [[ "$rc" == "0" ]] && { with_timeout 240 docker start -a "$cname" >"$dir/stdout.txt" 2>"$dir/stderr.txt" || rc=$?; }
  with_timeout 60 docker cp "$cname:/out/records.jsonl" "$dir/state/records.jsonl" >/dev/null 2>&1 || true
  with_timeout 30 docker rm -f "$cname" >/dev/null 2>&1 || true
  if [[ "$rc" != "0" ]]; then warn "The box exited with an error. Its messages:"; tail -n 15 "$dir/stderr.txt" >&2 2>/dev/null; return 1; fi
  sed 's/^/  /' "$dir/stdout.txt"
  log "  The box's network decisions (verdict, action, resource, rule):"
  local rec="$dir/state/records.jsonl"
  if [[ -f "$rec" ]]; then python3 "$HERE/local/decisions.py" "$rec" --net | sed 's/^/    /'; else warn "No decision log found under $dir/state"; fi
}

mode_local() {
  require_cmd docker python3
  RUN_STAMP="$(date +%Y%m%d-%H%M%S)"
  with_timeout 20 docker info >/dev/null 2>&1 || die "Docker is not running. Start Docker Desktop (and sign in), then retry."
  "$HERE/setup.sh" --local-only
  with_timeout 30 docker image inspect "$LOCAL_IMAGE" >/dev/null 2>&1 || { info "Pulling $LOCAL_IMAGE"; with_timeout 300 docker pull -q "$LOCAL_IMAGE" >/dev/null; }
  info "Round 1: the policy permits api.github.com and nothing else"
  sed -n '/^@id/,$p' "$HERE/local/policy.dw" | sed 's/^/    /' >&2
  run_local_round 1-github-only
  log ""
  info "Round 2: the same program, with one more permit appended (local/allow-example.dw)"
  run_local_round 2-plus-example "$HERE/local/allow-example.dw"
  log ""
  ok "Same program, same request: example.com was refused by default-deny, then allowed by one added permit."
}

# ================================================================ --dev: agentcore dev, locally
DEV_PID_FILE="$WORK/agentcore-dev.pid"
stop_dev() {
  if [[ -f "$DEV_PID_FILE" ]]; then
    local pid; pid="$(cat "$DEV_PID_FILE")"
    # A stale pid file plus PID reuse must not kill an unrelated process.
    if is_dev_process "$pid"; then kill "$pid" 2>/dev/null || true; fi
    local i=0; while kill -0 "$pid" 2>/dev/null && [[ $i -lt 20 ]]; do sleep 1; i=$((i + 1)); done
    rm -f "$DEV_PID_FILE"
  fi
}
start_dev() {
  local logf="$WORK/agentcore-dev.log" i=0
  : >"$logf"
  (cd "$PROJ_DIR" && exec agentcore dev --port "$DEV_PORT" >"$logf" 2>&1) &
  echo $! >"$DEV_PID_FILE"
  info "agentcore dev is building the image and starting the agent in Box (log: $logf)"
  while [[ $i -lt 420 ]]; do
    grep -q 'Application startup complete' "$logf" && { ok "Application startup complete (port $DEV_PORT)"; return 0; }
    grep -q 'failed to start' "$logf" && break
    kill -0 "$(cat "$DEV_PID_FILE")" 2>/dev/null || break
    sleep 3; i=$((i + 3))
  done
  tail -n 15 "$logf" >&2; stop_dev; die "agentcore dev did not start. See $logf."
}
invoke_local() {
  # invoke_local NAME -> print the agent's reply; its text is kept in $WORK/invoke-local-NAME.reply
  local out="$WORK/invoke-local-$1.txt"
  (cd "$PROJ_DIR" && with_timeout 240 agentcore invoke --local --runtime agent --port "$DEV_PORT" --payload "$(payload "$PROMPT_GITHUB")" >"$out" 2>&1) || true
  python3 "$HERE/local/sse_text.py" <"$out" >"$WORK/invoke-local-$1.reply" || { warn "No reply; raw output:"; tail -n 5 "$out" >&2; }
  sed 's/^/  /' "$WORK/invoke-local-$1.reply"
}
mode_dev() {
  "$HERE/setup.sh"
  aws_env
  aws sts get-caller-identity --query Account --output text >/dev/null 2>&1 || die "agentcore dev calls Amazon Bedrock with your AWS sign-in. Sign in (aws sso login) and retry."
  trap stop_dev EXIT
  python3 "$HERE/patches/apply.py" "$PROJ_DIR" deny-github
  info "Step 1: the Box profile allows no extra host. Asking the agent to fetch github"
  start_dev; invoke_local 1-denied; stop_dev
  log ""
  info "Step 2: add one entry to .box/agent/local/profile.toml:"
  sed 's/^/    /' "$HERE/patches/profile_allow_github.toml" >&2
  python3 "$HERE/patches/apply.py" "$PROJ_DIR" allow-github
  start_dev; invoke_local 2-allowed; stop_dev
  log ""
  grep -q '403 Forbidden' "$WORK/invoke-local-1-denied.reply" 2>/dev/null || die "Step 1 did not report the 403 from Box; see $WORK/invoke-local-1-denied.txt"
  grep -q '403 Forbidden' "$WORK/invoke-local-2-allowed.reply" 2>/dev/null && die "Step 2 was still denied; see $WORK/invoke-local-2-allowed.txt"
  [[ -s "$WORK/invoke-local-2-allowed.reply" ]] || die "Step 2 gave no reply; see $WORK/invoke-local-2-allowed.txt"
  ok "Denied with 'Tunnel connection failed: 403 Forbidden', then allowed after one profile entry."
}

# ================================================================ --real-aws: deploy, invoke, read the deny
record_state() {
  # Teardown deletes only the stack whose ID is recorded here, so a stack that merely has the same name is never touched.
  local sid rid cb
  sid="$(aws cloudformation describe-stacks --stack-name "$STACK" --query 'Stacks[0].StackId' --output text 2>/dev/null)" || return 1
  [[ -n "$sid" && "$sid" != "None" ]] || return 1
  rid="$(aws cloudformation describe-stacks --stack-name "$STACK" --query "Stacks[0].Outputs[?ExportName=='$STACK-agent-RuntimeId'].OutputValue" --output text)"
  cb="$(aws cloudformation describe-stack-resources --stack-name "$STACK" --query "StackResources[?ResourceType=='AWS::CodeBuild::Project'].PhysicalResourceId" --output text)"
  printf 'STACK_ID=%q\nRUNTIME_ID=%q\nCODEBUILD_PROJECT=%q\nREGION=%q\n' "$sid" "$rid" "$cb" "$REGION" >"$STATE_FILE"
  log "  stack:    $sid"; log "  runtime:  $rid"; log "  codebuild: $cb"
}
show_deny_logs() {
  local since="${1:-15m}" out="$WORK/runtime-logs.txt" i=0
  info "Box decisions in the Runtime logs (agentcore logs runtime --since $since --query '\"deny\"')"
  while [[ $i -lt 6 ]]; do
    (cd "$PROJ_DIR" && with_timeout 120 agentcore logs runtime --since "$since" --query '"deny"' >"$out" 2>&1) || true
    python3 "$HERE/local/decisions.py" - --cause <"$out" >/dev/null 2>&1 && break
    sleep 20; i=$((i + 1))   # records can take a little while to reach CloudWatch
  done
  python3 "$HERE/local/decisions.py" - --cause <"$out" | sed 's/^/  /' || warn "No deny records yet; retry with ./run.sh --logs in a minute."
}
mode_real() {
  "$HERE/setup.sh"
  aws_env
  local acct; acct="$(aws sts get-caller-identity --query Account --output text 2>/dev/null)" || die "Not signed in to AWS. Run 'aws sso login' (or set profile in config.yaml) and retry."
  log "  Account $acct, Region $REGION, stack $STACK"
  if [[ "$YES" != "1" ]]; then
    printf 'This deploys an AgentCore Runtime, Memory, Box gateway, ECR repo and CodeBuild project (about USD 0.30 per run). Continue? [y/N] ' >&2
    read -r a; [[ "$a" == y || "$a" == Y ]] || die "Stopped before creating anything."
  fi
  # Refuse to deploy over a stack of the same name that this demo did not create.
  local live; live="$(aws cloudformation describe-stacks --stack-name "$STACK" --query 'Stacks[0].StackId' --output text 2>/dev/null)" || live=""
  if [[ -n "$live" && "$live" != "None" ]]; then
    load_state
    [[ "$STACK_ID" == "$live" ]] || die "A stack named $STACK already exists in $REGION and this demo did not create it (stack ID not in $STATE_FILE). Change project_name or region in config.yaml, or remove that stack yourself."
  fi
  python3 "$HERE/patches/apply.py" "$PROJ_DIR" allow-github
  info "agentcore build (each allowed host becomes a target on the Box gateway)"
  (cd "$PROJ_DIR" && agentcore build --region "$REGION" >"$WORK/build.log" 2>&1) || { tail -n 20 "$WORK/build.log" >&2; die "agentcore build failed"; }
  grep -E 'gateway target|built project' "$WORK/build.log" | sed 's/^/  /' >&2 || true
  info "agentcore deploy (the first deploy takes a few minutes while CodeBuild builds the image)"
  (cd "$PROJ_DIR" && agentcore deploy --region "$REGION" >&2) || { record_state >/dev/null 2>&1 || true; die "agentcore deploy failed. ./teardown.sh removes what it created."; }
  record_state
  info "agentcore status"
  (cd "$PROJ_DIR" && agentcore status --region "$REGION" --json 2>/dev/null) | python3 -c '
import json,sys
def walk(r, d=0):
    print("  " * (d + 1) + "{} {} {}".format(r.get("resourceType"), r.get("name"), r.get("deploymentState")))
    for c in r.get("children") or []: walk(c, d + 1)
doc = json.load(sys.stdin)
for r in doc.get("resources") or []: walk(r)' 2>/dev/null || (cd "$PROJ_DIR" && agentcore status --region "$REGION" | tail -n 20)
  info "Invoking the deployed agent: one allowed host (github), one that is not (example)"
  local out="$WORK/invoke-deployed.txt"
  (cd "$PROJ_DIR" && with_timeout 300 agentcore invoke --runtime agent --region "$REGION" --payload "$(payload "$PROMPT_BOTH")" >"$out" 2>&1) || true
  python3 "$HERE/local/sse_text.py" <"$out" | sed 's/^/  /' || { warn "No reply; raw output:"; tail -n 5 "$out" >&2; }
  show_deny_logs 15m
  log ""
  ok "Deployed. When you are done: ./teardown.sh (removes the stack and the log groups it leaves)."
}

case "$MODE" in
  local) mode_local ;;
  dev) mode_dev ;;
  real) mode_real ;;
  logs) aws_env; show_deny_logs 30m ;;
  emulator) die "No Emulator mode: Box enforces its policy inside the agent's sandbox, not through an AWS API, and the deployed Runtime's InvokeAgentRuntime is not emulated. Use --local for a \$0 rehearsal (see README)." ;;
esac
