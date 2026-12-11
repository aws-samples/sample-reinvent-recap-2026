#!/usr/bin/env bash
# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
# R041 teardown: delete the harness (and wait), the execution role, and the harness's runtime log groups.
# Touches only what this demo created: the role must carry the project tag, the harness must run under
# the demo's role, and log groups are matched on the harness name. With no harness left, name-matched
# log groups are only listed, and deleted only with --yes. Safe to run more than once.
#
#   ./teardown.sh [--yes]        ask once, then delete
#   ./teardown.sh --check        read-only: report what exists, delete nothing
#   ./teardown.sh --all --yes    same as --yes (one mode, real AWS); no prompts, for scripted cleanup
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib.sh
source "$HERE/lib.sh"

YES=0; CHECK=0; ALL=0
# shellcheck disable=SC2034  # YES is read by confirm() in lib.sh
while [[ $# -gt 0 ]]; do
  case "$1" in
    --yes) YES=1 ;;
    --all) ALL=1 ;;
    --check) CHECK=1 ;;
    -h|--help) sed -n '4,10p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) die "Unknown option '$1'. Try --help." ;;
  esac
  shift
done
td_init "$HERE"
load_config
ACCOUNT="$(account_id)"
info "Account $(masked "$ACCOUNT")   Region $R041_REGION"
show_identity "$ACCOUNT"

RT="/aws/bedrock-agentcore/runtimes/"
# log_groups -> this harness's runtime log groups: names starting <harness>- or harness_<harness>-
# under the runtimes prefix. The harness name is validated to [A-Za-z0-9_], so it is safe in JMESPath.
log_groups() {
  aws logs describe-log-groups --log-group-name-prefix "$RT" --output text \
    --query "logGroups[?starts_with(logGroupName, '${RT}${R041_HARNESS_NAME}-') || starts_with(logGroupName, '${RT}harness_${R041_HARNESS_NAME}-')].logGroupName"
}

# read_state -> sets HARNESS_STATE (none | owned ID STATUS | foreign ID ROLE), HKIND, ROLE_STATE, LOGS_FOUND
read_state() {
  HARNESS_STATE="$(admin check)"
  HKIND="${HARNESS_STATE%% *}"
  role_state "$R041_ROLE_NAME"
  LOGS_FOUND="$(log_groups)"
}

read_state
H0="$HKIND"; R0="$ROLE_STATE"; L0="$LOGS_FOUND"
FOREIGN_H="harness $R041_HARNESS_NAME"
FOREIGN_WHY="not created by this demo (its execution role is not $R041_ROLE_NAME); left alone"
FOREIGN_R="IAM role $R041_ROLE_NAME"
FOREIGN_RWHY="exists without the project=$PROJECT_TAG tag; left alone"

if [[ "$CHECK" == "1" ]]; then
  info "Check (read-only): nothing is deleted"
  case "$H0" in
    owned) td_found "harness $R041_HARNESS_NAME (${HARNESS_STATE#owned })" ;;
    foreign) td_kept "$FOREIGN_H" "$FOREIGN_WHY" ;;
    *) td_none "harness $R041_HARNESS_NAME" ;;
  esac
  case "$R0" in
    ours) td_found "IAM role $R041_ROLE_NAME" ;;
    foreign) td_kept "$FOREIGN_R" "$FOREIGN_RWHY" ;;
    *) td_none "IAM role $R041_ROLE_NAME" ;;
  esac
  if [[ "$H0" == "foreign" ]]; then
    td_kept "runtime log groups of harness $R041_HARNESS_NAME" "belong to a harness this demo did not create; left alone"
  elif [[ -n "$L0" ]]; then
    for g in $L0; do td_found "log group $g"; done
  else
    td_none "runtime log groups of harness $R041_HARNESS_NAME"
  fi
  exit 0
fi

confirm "Delete harness $R041_HARNESS_NAME, role $R041_ROLE_NAME and the harness's runtime log groups (only those this demo created)?"

info "Harness $R041_HARNESS_NAME (waits until get-harness says ResourceNotFound)"
case "$H0" in
  owned) admin delete ;;
  foreign) warn "Harness $R041_HARNESS_NAME: $FOREIGN_WHY." ;;
  *) log "  no harness named $R041_HARNESS_NAME" ;;
esac

info "IAM role $R041_ROLE_NAME"
case "$R0" in
  ours)
    for p in $(aws iam list-role-policies --role-name "$R041_ROLE_NAME" --query PolicyNames --output text); do
      aws iam delete-role-policy --role-name "$R041_ROLE_NAME" --policy-name "$p"; log "  deleted inline policy $p"
    done
    for a in $(aws iam list-attached-role-policies --role-name "$R041_ROLE_NAME" --query 'AttachedPolicies[].PolicyArn' --output text); do
      aws iam detach-role-policy --role-name "$R041_ROLE_NAME" --policy-arn "$a"; log "  detached $a"
    done
    aws iam delete-role --role-name "$R041_ROLE_NAME"; log "  deleted role" ;;
  foreign) warn "Role $R041_ROLE_NAME: $FOREIGN_RWHY." ;;
  *) log "  no role named $R041_ROLE_NAME" ;;
esac

info "Runtime log groups of harness $R041_HARNESS_NAME"
# A name match proves ownership only while the demo's harness exists. With no harness, a log group
# that merely starts with the name may be another runtime's: list it, delete it only with --yes.
LOGS_KEPT=0
if [[ "$H0" == "foreign" ]]; then
  log "  skipped: the harness is not this demo's"
elif [[ -n "$L0" && "$H0" != "owned" && "$YES" != "1" ]]; then
  LOGS_KEPT=1
  for g in $L0; do log "  kept $g (no harness left to prove it is this demo's)"; done
  log "  Delete them with: $(td_cmd --yes)"
elif [[ -n "$L0" ]]; then
  for g in $L0; do aws logs delete-log-group --log-group-name "$g"; log "  deleted $g"; done
else
  log "  none"
fi
log "  Note: runtime log groups never expire (default retention); teardown is what removes them."

info "Sweep for leftovers"
read_state
LEFT=0
STEPS="$(td_cmd --yes)"
left_or_removed() { # DESC WAS_THERE NOW_THERE
  if [[ "$2" != "1" ]]; then return 0; fi
  if [[ "$3" == "1" ]]; then LEFT=1; td_left "$1" "$STEPS"; else td_removed "$1"; fi
}
case "$H0" in
  owned) left_or_removed "harness $R041_HARNESS_NAME" 1 "$([[ "$HKIND" == owned ]] && echo 1 || echo 0)" ;;
  foreign) td_kept "$FOREIGN_H" "$FOREIGN_WHY" ;;
  *) td_none "harness $R041_HARNESS_NAME" ;;
esac
case "$R0" in
  ours) left_or_removed "IAM role $R041_ROLE_NAME" 1 "$([[ "$ROLE_STATE" == ours ]] && echo 1 || echo 0)" ;;
  foreign) td_kept "$FOREIGN_R" "$FOREIGN_RWHY" ;;
  *) td_none "IAM role $R041_ROLE_NAME" ;;
esac
if [[ "$H0" == "foreign" ]]; then
  td_kept "runtime log groups of harness $R041_HARNESS_NAME" "belong to a harness this demo did not create; left alone"
elif [[ "$LOGS_KEPT" == "1" ]]; then
  for g in $L0; do td_kept "log group $g" "no harness left to prove it is this demo's; rerun with --yes to delete"; done
elif [[ -n "$L0" ]]; then
  for g in $L0; do
    now=0; case " $(printf '%s' "$LOGS_FOUND" | tr '\t' ' ') " in *" $g "*) now=1 ;; esac
    left_or_removed "log group $g" 1 "$now"
  done
else
  td_none "runtime log groups of harness $R041_HARNESS_NAME"
fi

if [[ "$LEFT" == "1" ]]; then
  [[ "$ALL" == "1" ]] && exit 0
  die "Something this demo created is left. Check the lines above."
fi
ok "Teardown complete. Everything this demo created in $R041_REGION is gone (IAM roles are global)."
