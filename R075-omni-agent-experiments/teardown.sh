#!/usr/bin/env bash
# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
# Remove everything the demo created, then prove it is gone.
#
#   ./teardown.sh          asks before deleting
#   ./teardown.sh --yes    no question (for scripts; --all --yes does the same)
#
# Deletes: every run of the experiment and the experiment itself, the results log group, the
# AgentCore evaluation results log group (only together with this demo's experiment), the IAM role and its inline policy,
# and the local out/ folder. Left alone on purpose: the account's shared aws/spans log group (the
# agent's spans age out with its retention) and the Transaction Search setting.
#
# Ownership checks: the role and the results log group are deleted only when they carry the tag
# demo=<name_prefix> that setup.sh puts on them. An experiment is deleted only when it targets this
# demo's service and runs as this demo's role. Anything else is reported as SKIP and not touched.
set -euo pipefail
YES=0
while [[ $# -gt 0 ]]; do
  case "$1" in
    --yes|--all) YES=1 ;;   # --all --yes: full cleanup with no prompt, for scripts
    --check) echo "This teardown has no read-only --check mode. Nothing was deleted." >&2; exit 2 ;;
    -h|--help) sed -n '4,16p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "Unknown option '$1'. Nothing was deleted. Try --help." >&2; exit 2 ;;
  esac; shift
done
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib.sh"
require_cmd aws uv
aws_env

ACCOUNT="$(account_id)" || die "No AWS credentials. Sign in and export AWS_PROFILE."
info "Teardown in account $ACCOUNT, $REGION"
if [[ "$YES" != "1" ]]; then
  read -r -p "Delete experiment $EXPERIMENT, role $ROLE_NAME and log group $RESULTS_LOG_GROUP in account $ACCOUNT, $REGION? [y/N] " a
  [[ "$a" == "y" || "$a" == "Y" ]] || die "Stopped, nothing deleted."
fi
# Only an agent started by this checkout's run_gate.sh (it starts it by this absolute path).
pkill -f "$HERE/agent/support_agent.py" 2>/dev/null || true

# IDs of the experiments with this demo's name and service (the state file may be gone).
exp_ids_by_name() {
  experiments list --service-name "$SERVICE_NAME" --output json 2>/dev/null | (cd "$HERE" && uv run --quiet python -c '
import json, sys
text = sys.stdin.read().strip()
print(" ".join(e["experimentId"] for e in (json.loads(text) if text else []) if e["name"] == sys.argv[1]))
' "$EXPERIMENT")
}

# Prints the ID when the experiment targets this demo's service and runs as this demo's role.
exp_is_ours() { # exp_is_ours EXPERIMENT_ID
  experiments get "$1" --output json 2>/dev/null | (cd "$HERE" && uv run --quiet python -c '
import json, sys
exp = json.loads(sys.stdin.read() or "{}")
role = ((exp.get("experimentConfig") or {}).get("dataset") or {}).get("executionRoleArn")
if (exp.get("target") or {}).get("serviceName") == sys.argv[2] and role == sys.argv[3]:
    print(sys.argv[1])
' "$1" "$SERVICE_NAME" "$ROLE_ARN") || true  # cannot prove it is ours: not ours
}

owned_exp_ids() {
  local id
  for id in $(exp_ids_by_name); do exp_is_ours "$id"; done
}

SKIPPED=0  # resources found but not touched because this demo cannot show it created them
ROLE_ARN="$(role_arn)"
EXP_IDS="$(owned_exp_ids | tr '\n' ' ')"
ALL_IDS="$(exp_ids_by_name)"
for id in $ALL_IDS; do
  case " $EXP_IDS " in
    *" $id "*) ;;
    *) SKIPPED=$((SKIPPED + 1))
       printf 'SKIP  experiment %s named %s: not bound to service %s and role %s, not touched\n' \
         "$id" "$EXPERIMENT" "$SERVICE_NAME" "$ROLE_NAME" ;;
  esac
done
DELETED_EXP=0  # the evaluation log group is ours only when this run deleted this demo's experiment
if [[ -n "${EXP_IDS// /}" ]]; then
  for id in $EXP_IDS; do
    info "Deleting experiment $EXPERIMENT ($id) and its runs"
    experiments delete "$id" --yes >&2
    DELETED_EXP=1
  done
else
  ok "No experiment of this demo named $EXPERIMENT"
fi

# Log groups by full name, never by prefix or wildcard. The results group is ours only with the tag.
# The evaluation group is created by the service and cannot carry our tag. Its name ends in the
# service name, which another run may reuse, so it is deleted only together with our experiment.
EVAL_LOG_GROUP="/aws/cloudwatch/evaluations/results/$SERVICE_NAME"
log_group_exists() { [[ -n "$(aws logs describe-log-groups --log-group-name-prefix "$1" \
  --query "logGroups[?logGroupName=='$1'].logGroupName" --output text)" ]]; }
SKIP_GROUP=""
if log_group_exists "$RESULTS_LOG_GROUP"; then
  if group_is_ours "$RESULTS_LOG_GROUP"; then
    aws logs delete-log-group --log-group-name "$RESULTS_LOG_GROUP"; ok "Deleted log group $RESULTS_LOG_GROUP"
  else
    SKIP_GROUP="$RESULTS_LOG_GROUP"; SKIPPED=$((SKIPPED + 1))
    printf 'SKIP  log group %s: no tag demo=%s, not touched\n' "$RESULTS_LOG_GROUP" "$PREFIX"
  fi
fi
SKIP_EVAL=0
if log_group_exists "$EVAL_LOG_GROUP"; then
  if [[ "$DELETED_EXP" == "1" ]]; then
    aws logs delete-log-group --log-group-name "$EVAL_LOG_GROUP"; ok "Deleted log group $EVAL_LOG_GROUP"
  else
    SKIP_EVAL=1; SKIPPED=$((SKIPPED + 1))
    printf 'SKIP  log group %s: no experiment of this demo was deleted in this run, not touched\n' "$EVAL_LOG_GROUP"
    log "    If it is yours: aws logs delete-log-group --log-group-name $EVAL_LOG_GROUP --region $REGION"
  fi
fi

SKIP_ROLE=0
if aws iam get-role --role-name "$ROLE_NAME" >/dev/null 2>&1; then
  if role_is_ours; then
    aws iam delete-role-policy --role-name "$ROLE_NAME" --policy-name "$PREFIX-experiment-results" 2>/dev/null || true
    aws iam delete-role --role-name "$ROLE_NAME"; ok "Deleted role $ROLE_NAME"
  else
    SKIP_ROLE=1; SKIPPED=$((SKIPPED + 1))
    printf 'SKIP  role %s: no tag demo=%s, not touched\n' "$ROLE_NAME" "$PREFIX"
  fi
fi
rm -rf "$OUT"

info "Leftover check"
FAIL=0
gone() { if "$@" >/dev/null 2>&1; then printf 'LEFT  %s\n' "$*"; FAIL=1; else printf 'GONE  %s\n' "$*"; fi; }
if [[ "$SKIP_ROLE" == "0" ]]; then gone aws iam get-role --role-name "$ROLE_NAME"; fi
for id in $EXP_IDS; do
  # Not-found proof from the API itself (a non-zero exit means the get failed).
  if OUTPUT="$(experiments get "$id" 2>&1)"; then printf 'LEFT  experiment %s\n' "$id"; FAIL=1
  else printf 'GONE  experiment %s: %s\n' "$id" "$(printf '%s' "$OUTPUT" | tail -n 1)"; fi
done
for g in "$RESULTS_LOG_GROUP" "$EVAL_LOG_GROUP"; do
  [[ "$g" == "$SKIP_GROUP" ]] && continue
  [[ "$g" == "$EVAL_LOG_GROUP" && "$SKIP_EVAL" == "1" ]] && continue
  n="$(aws logs describe-log-groups --log-group-name-prefix "$g" --query "length(logGroups[?logGroupName=='$g'])" --output text)"
  printf '%s  log group %s (matches: %s)\n' "$([[ "$n" == "0" ]] && echo GONE || echo LEFT)" "$g" "$n"
  [[ "$n" == "0" ]] || FAIL=1
done
LEFT_EXP="$(owned_exp_ids | tr '\n' ' ')"
printf '%s  experiments of this demo named %s: %s\n' "$([[ -z "${LEFT_EXP// /}" ]] && echo GONE || echo LEFT)" "$EXPERIMENT" "${LEFT_EXP:-none}"
[[ -z "${LEFT_EXP// /}" ]] || FAIL=1
ROLES=""
for r in $(aws iam list-roles --query "Roles[?starts_with(RoleName, '$PREFIX-')].RoleName" --output text); do
  if role_is_ours "$r"; then ROLES+="$r "; fi
done
printf '%s  IAM roles of this demo starting %s-: %s\n' "$([[ -z "$ROLES" ]] && echo GONE || echo LEFT)" "$PREFIX" "${ROLES:-none}"
[[ -z "$ROLES" ]] || FAIL=1
[[ "$FAIL" == "0" ]] || die "Something is left; see LEFT lines above."
if [[ "$SKIPPED" == "0" ]]; then ok "Teardown complete, nothing left."
else warn "Teardown complete for what this demo created. $SKIPPED resource(s) were not touched: see the SKIP lines above."; fi
