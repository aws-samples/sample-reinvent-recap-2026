#!/usr/bin/env bash
# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
# R044 teardown: CDK stack (alarm + topic), harness (waits), execution role, the harness's log groups.
# Safe to run more than once. Deletes only what carries the demo's ownership tag (project=
# r044-agentcore-cost-visibility) or what belongs to the tagged harness; anything else is left
# alone and reported. Then sweeps for leftovers.
#
#   ./teardown.sh [--yes]   (--all --yes does the same, for scripts)
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib.sh
source "$HERE/lib.sh"

YES=0
while [[ $# -gt 0 ]]; do
  case "$1" in
    --yes|--all) YES=1 ;;   # --all --yes: full cleanup with no prompt, for scripts
    --check) echo "This teardown has no read-only --check mode. Nothing was deleted." >&2; exit 2 ;;
    -h|--help) sed -n '4,9p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "Unknown option '$1'. Nothing was deleted. Try --help." >&2; exit 2 ;;
  esac; shift
done
load_config
ACCOUNT="$(account_id)"
info "Account $(masked "$ACCOUNT")   Region $R044_REGION"
confirm "Delete stack $R044_STACK_NAME, harness $R044_HARNESS_NAME, role $R044_ROLE_NAME and the harness's log groups (only if tagged ${OWNER_TAG_KEY}=${OWNER_TAG_VALUE})?"

# Ownership first: refuse before anything is deleted if a named resource is not ours.
if stack_exists "$R044_STACK_NAME" && ! stack_owned "$R044_STACK_NAME"; then
  die "Stack $R044_STACK_NAME exists but is not tagged ${OWNER_TAG_KEY}=${OWNER_TAG_VALUE}. Nothing was deleted."
fi
if aws iam get-role --role-name "$R044_ROLE_NAME" >/dev/null 2>&1 && ! role_owned "$R044_ROLE_NAME"; then
  die "Role $R044_ROLE_NAME exists but is not tagged ${OWNER_TAG_KEY}=${OWNER_TAG_VALUE}. Nothing was deleted."
fi
# Read the Runtime id before the harness goes: it is the prefix of the harness's own log groups.
# This also refuses (exit 1) when a harness with this name lacks the ownership tag.
RUNTIME_ID="$(admin runtime-id)"

info "CDK stack $R044_STACK_NAME (alarm $R044_ALARM_NAME and its SNS topic)"
if stack_exists "$R044_STACK_NAME"; then
  cdk_app destroy "$R044_STACK_NAME" --force >&2
else
  log "  no stack named $R044_STACK_NAME"
fi

info "Harness $R044_HARNESS_NAME (waits until get-harness says ResourceNotFound)"
admin delete

info "IAM role $R044_ROLE_NAME"
if aws iam get-role --role-name "$R044_ROLE_NAME" >/dev/null 2>&1; then
  for p in $(aws iam list-role-policies --role-name "$R044_ROLE_NAME" --query PolicyNames --output text); do
    aws iam delete-role-policy --role-name "$R044_ROLE_NAME" --policy-name "$p"; log "  deleted inline policy $p"
  done
  for a in $(aws iam list-attached-role-policies --role-name "$R044_ROLE_NAME" --query 'AttachedPolicies[].PolicyArn' --output text); do
    aws iam detach-role-policy --role-name "$R044_ROLE_NAME" --policy-arn "$a"; log "  detached $a"
  done
  aws iam delete-role --role-name "$R044_ROLE_NAME"; log "  deleted role"
else
  log "  no role named $R044_ROLE_NAME"
fi

# Read-only: every runtime log group whose name mentions r044, owned or not. Used for the sweep.
r044_log_groups() {
  aws logs describe-log-groups --log-group-name-prefix /aws/bedrock-agentcore/ \
    --query "logGroups[?contains(logGroupName, 'r044')].logGroupName" --output text
}
info "Log groups of this harness's Runtime (prefix /aws/bedrock-agentcore/runtimes/<runtime-id>-)"
GROUPS_FOUND=""
if [[ -n "$RUNTIME_ID" ]]; then
  GROUPS_FOUND="$(aws logs describe-log-groups \
    --log-group-name-prefix "/aws/bedrock-agentcore/runtimes/${RUNTIME_ID}-" \
    --query 'logGroups[].logGroupName' --output text)"
fi
for g in $GROUPS_FOUND; do aws logs delete-log-group --log-group-name "$g"; log "  deleted $g"; done
[[ -z "$GROUPS_FOUND" ]] && log "  none owned by a tagged harness"

info "Sweep for leftovers"
LEFT_S="$(aws cloudformation describe-stacks --stack-name "$R044_STACK_NAME" --query 'Stacks[0].StackStatus' --output text 2>/dev/null || true)"
LEFT_A="$(aws cloudwatch describe-alarms --alarm-name-prefix r044 --query 'MetricAlarms[].AlarmName' --output text)"
LEFT_T="$(aws sns list-topics --query "Topics[?contains(TopicArn, ':r044')].TopicArn" --output text)"
LEFT_H="$(admin list | grep -i r044 || true)"
LEFT_R="$(aws iam list-roles --query "Roles[?starts_with(RoleName, 'r044')].RoleName" --output text)"
LEFT_L="$(r044_log_groups)"

# Only this demo's own names fail the sweep. Other r044* matches belong to someone else (another
# copy, another config) and were never touched: they are printed as a NOTE, not an error.
OURS=""
for a in $LEFT_A; do [[ "$a" == "$R044_ALARM_NAME" ]] && OURS+="alarm $a; "; done
for t in $LEFT_T; do [[ "$t" == *":${R044_ALARM_NAME}-topic" ]] && OURS+="topic $t; "; done
while read -r h _; do
  [[ -n "${h:-}" && "$h" == "$R044_HARNESS_NAME" ]] && OURS+="harness $h; "
done <<< "$LEFT_H"
for r in $LEFT_R; do [[ "$r" == "$R044_ROLE_NAME" ]] && OURS+="role $r; "; done
for g in $LEFT_L; do
  if [[ ( -n "$RUNTIME_ID" && "$g" == *"/runtimes/${RUNTIME_ID}-"* ) || "$g" == *"$R044_HARNESS_NAME"* ]]; then
    OURS+="log group $g; "
  fi
done
log "  stacks:    ${LEFT_S:-none}"; log "  alarms:    ${LEFT_A:-none}"; log "  topics:    ${LEFT_T:-none}"
log "  harnesses: ${LEFT_H:-none}"; log "  roles:     ${LEFT_R:-none}"; log "  logs:      ${LEFT_L:-none}"
FILTERS="$(cost_metric_filters)"
if [[ -n "$FILTERS" ]]; then
  warn "Cost metric filters on $SPANS_LOG_GROUP are still on: $FILTERS"
  warn "They came from the console toggle, so turn them off there: AgentCore console > Observability >"
  warn "Trends and distribution > Manage > Agent metrics > select the agent > Disable."
fi
if [[ -n "$LEFT_L" ]]; then
  warn "Log groups listed above are not tied to a harness this script could prove it owns, so it left them."
  warn "If they are yours, remove each by hand with the AWS CLI logs delete command, after checking the name."
fi
[[ -z "$LEFT_S$OURS" ]] || die "This demo's resources are left: ${LEFT_S:+stack $R044_STACK_NAME ($LEFT_S); }${OURS}Check the lines above."
if [[ -n "$LEFT_A$LEFT_T$LEFT_H$LEFT_R$LEFT_L" ]]; then
  warn "Other r044* resources listed above are not this demo's names, so they were left alone."
  ok "Teardown complete. None of this demo's resources are left in $R044_REGION (IAM roles are global)."
else
  ok "Teardown complete. Nothing named r044 is left in $R044_REGION (IAM roles are global)."
fi
