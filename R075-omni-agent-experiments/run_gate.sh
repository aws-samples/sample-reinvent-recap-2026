#!/usr/bin/env bash
# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
# R075 CloudWatch Omni agent experiments: a pass/fail gate for a support agent.
#
#   ./run_gate.sh good    (default) the good prompt vs the last passing run: expect Passed, exit 0.
#                         Makes the first passing run (no control) first if the experiment has none.
#   ./run_gate.sh bad     the worse prompt vs the last passing run: expect Failed, exit 1, regressed cases
#   ./run_gate.sh first   one run of the good prompt with no control run (the experiment's first pass)
#   ./run_gate.sh check   `experiments check`: credentials, API, dataset, scoring, the agent's spans
#
# Each run starts the agent on 127.0.0.1 with that prompt, runs the 10 cases, waits about 3 minutes
# for the spans to reach CloudWatch, scores them with Builtin.Correctness and exits with the verdict.
set -euo pipefail
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib.sh"

MODE="${1:-good}"
usage() { sed -n '4,12p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; }
AGENT_PID=""
stop_agent() { if [[ -n "$AGENT_PID" ]]; then kill "$AGENT_PID" 2>/dev/null || true; wait "$AGENT_PID" 2>/dev/null || true; AGENT_PID=""; fi; }
trap stop_agent EXIT

start_agent() { # start_agent good|bad
  local prompt="$HERE/versions/$1_prompt.txt" i
  [[ -f "$prompt" ]] || die "No prompt file $prompt."
  local spec="$AGENT_ENDPOINT"
  [[ "$spec" == /* ]] || spec="$HERE/$spec"
  grep -Eq "\"url\"[[:space:]]*:[[:space:]]*\"http://127\.0\.0\.1:${AGENT_PORT}/invoke\"" "$spec" \
    || die "agent_port $AGENT_PORT does not match the url in $spec. Change both together."
  if curl -s --max-time 2 "http://127.0.0.1:$AGENT_PORT/" >/dev/null 2>&1; then
    die "Something already listens on 127.0.0.1:$AGENT_PORT. Stop it first (lsof -i :$AGENT_PORT)."
  fi
  mkdir -p "$OUT"
  # The AWS Distro for OpenTelemetry exports the Strands spans to CloudWatch (aws/spans).
  # AWS_GENAI_CONTENT_EXTRACTION_OPT_OUT=true keeps prompts and answers on the spans: the evaluators read them.
  (cd "$HERE" && \
    AGENT_OBSERVABILITY_ENABLED=true AWS_GENAI_CONTENT_EXTRACTION_OPT_OUT=true \
    OTEL_PYTHON_DISTRO=aws_distro OTEL_PYTHON_CONFIGURATOR=aws_configurator \
    OTEL_RESOURCE_ATTRIBUTES="service.name=$SERVICE_NAME,deployment.environment.name=$ENVIRONMENT" \
    OTEL_EXPORTER_OTLP_PROTOCOL=http/protobuf OTEL_TRACES_EXPORTER=otlp \
    OTEL_LOGS_EXPORTER=none OTEL_METRICS_EXPORTER=none \
    R075_PROMPT_FILE="$prompt" R075_AGENT_PORT="$AGENT_PORT" MODEL_ID="$MODEL_ID" \
    exec uv run --quiet opentelemetry-instrument python "$HERE/agent/support_agent.py") >"$OUT/agent-$1.log" 2>&1 &
  AGENT_PID=$!
  for i in $(seq 1 30); do
    if curl -sf --max-time 2 "http://127.0.0.1:$AGENT_PORT/" >/dev/null 2>&1; then
      ok "Agent up on http://127.0.0.1:$AGENT_PORT/invoke with versions/$1_prompt.txt ($MODEL_ID)"; return 0
    fi
    sleep 1
  done
  tail -n 20 "$OUT/agent-$1.log" >&2
  die "The agent did not start; log above."
}

run_one() { # run_one good|bad RULE_FILE with-control|no-control -> sets RC
  local prompt="$1" rule="$2" control="$3" json="$OUT/last-run.json" ids
  local -a extra=()
  local note="no control run"
  if [[ "$control" == "with-control" ]]; then extra=(--control latest-passed); note="control: latest-passed"; fi
  start_agent "$prompt"
  info "experiments run: prompt=$prompt, rule=${rule##*/}, $note"
  log "    10 cases, then about $((EVAL_DELAY / 60)) minutes waiting for spans, then scoring. Progress below."
  set +e
  experiments run \
    --experiment "$EXPERIMENT" \
    --agent-endpoint "$AGENT_ENDPOINT" \
    --service-name "$SERVICE_NAME" --environment "$ENVIRONMENT" \
    --dataset "$DATASET" \
    --rule "$rule" ${extra[@]+"${extra[@]}"} \
    --agent-version "$prompt-prompt" --metadata "prompt=$prompt" \
    --execution-role-arn "$(role_arn)" --results-log-group "$RESULTS_LOG_GROUP" \
    --tag "demo=$PREFIX" --evaluation-delay "$EVAL_DELAY" \
    --output json > "$json"
  RC=$?
  set -e
  stop_agent
  if [[ ! -s "$json" ]]; then
    warn "The SDK wrote no run record (exit code $RC). Its message is above."
    printf 'Verdict: none, setup or API error  (exit code %s)\n' "$RC"
    return 0
  fi
  ids="$(r075 ids "$json")"
  mkdir -p "$OUT/runs"; mv "$json" "$OUT/runs/${ids#* }.json"
  save_state EXPERIMENT_ID "${ids%% *}"
  [[ "$RC" == "0" && "$control" == "no-control" ]] && save_state FIRST_PASSED_RUN "${ids#* }"
  echo
  r075 show "$OUT/runs/${ids#* }.json"
}

print_links() {
  load_state
  echo
  info "See both runs side by side: Omni web UI, Experiments, $EXPERIMENT, Runs table (tokens and estimated cost per run)"
  log "    CloudWatch console: https://$REGION.console.aws.amazon.com/cloudwatch/home?region=$REGION"
  log "    or: (cd $HERE && uv run experiments list ${EXPERIMENT_ID:-<experimentId>} --region $REGION)"
}

aws_env
RC=0
case "$MODE" in
  check)
    experiments check --agent-endpoint "$AGENT_ENDPOINT" --dataset "$DATASET" \
      --service-name "$SERVICE_NAME" --evaluators Builtin.Correctness
    exit $? ;;
  first)
    run_one good "$HERE/rules/first-run.json" no-control ;;
  good)
    load_state
    if [[ -z "${FIRST_PASSED_RUN:-}" ]]; then
      info "No passing run yet, so --control latest-passed has nothing to compare with. Making the first one."
      run_one good "$HERE/rules/first-run.json" no-control
      [[ "$RC" == "0" ]] || { printf 'Exit code: %s\n' "$RC"; exit "$RC"; }
    fi
    run_one good "$HERE/rules/release-gates.json" with-control ;;
  bad)
    run_one bad "$HERE/rules/release-gates.json" with-control ;;
  -h|--help) usage; exit 0 ;;
  *) usage; exit 3 ;;
esac
print_links
printf 'Exit code: %s\n' "$RC"
exit "$RC"
