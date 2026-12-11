#!/usr/bin/env bash
# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
# Remove everything the demo creates. Safe to run again.
#
#   ./teardown.sh             local containers and run files, agentcore dev, and the AWS deployment
#   ./teardown.sh --local     only the local parts (no AWS calls)
#   ./teardown.sh --purge     also delete the work dir's AgentCore CLI, Box downloads and project
#   ./teardown.sh --check     read-only: report what exists (AWS, local containers, run files, cache); deletes nothing
#   ./teardown.sh --all --yes everything above plus --purge, no prompts (for scripted cleanup)
#
# The AWS part follows the documented cleanup for Box projects: record the stack ID, Runtime ID and
# CodeBuild project; `agentcore remove all --yes`; `agentcore deploy --yes`; then delete the log groups
# CloudFormation keeps (DELETE_SKIPPED) and the Runtime and CodeBuild log groups, by full name only.
set -euo pipefail
LOCAL_ONLY=0; PURGE=0; CHECK=0; ALL=0
for a in "$@"; do
  case "$a" in
    --local) LOCAL_ONLY=1 ;;
    --purge) PURGE=1 ;;
    --check) CHECK=1 ;;
    --all) ALL=1; PURGE=1 ;;
    --yes) ;;   # accepted for scripted cleanup; this script never prompts
    -h|--help) sed -n '4,10p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) printf 'Unknown option %s. Try --help.\n' "$a" >&2; exit 2 ;;
  esac
done
[[ "$CHECK" == "1" && "$ALL" == "1" ]] && { echo "Use either --check or --all, not both." >&2; exit 2; }
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib.sh"
td_init "$HERE"
REPORTING=0; [[ "$CHECK" == "1" || "$ALL" == "1" ]] && REPORTING=1
LEFT=0; LEFT0=0   # LEFT0: count before the AWS part, so a Docker problem does not block the AWS cleanup
left() { td_left "$@"; LEFT=$((LEFT + 1)); }   # left DESC STEPS

# ---------------------------------------------------------------- helpers
docker_ready() { command -v docker >/dev/null 2>&1 && with_timeout 10 docker info >/dev/null 2>&1; }
dir_size() { du -sh "$1" 2>/dev/null | awk '{print $1}'; }
PROFARG=""; [[ -n "$PROFILE" ]] && PROFARG=" --profile $PROFILE"

# is_dev_process (lib.sh) guards every kill of a recorded PID.

# ---------------------------------------------------------------- local
local_files() { # prints the run files that exist
  local f
  for f in "$WORK/local-run" "$WORK"/invoke-*.txt "$WORK"/invoke-*.reply "$WORK/runtime-logs.txt" "$WORK/agentcore-dev.log" "$WORK/build.log" "$WORK/agentcore-dev.pid"; do
    [[ -e "$f" ]] && printf '%s\n' "$f"
  done
  return 0
}

local_part() {
  local pidf="$WORK/agentcore-dev.pid" c names have
  # agentcore dev
  local alive=0
  [[ -f "$pidf" ]] && kill -0 "$(cat "$pidf" 2>/dev/null)" 2>/dev/null && is_dev_process "$(cat "$pidf")" && alive=1
  if [[ "$CHECK" == "1" ]]; then
    [[ "$alive" == "1" ]] && td_found "agentcore dev process (pid $(cat "$pidf"))" || td_none "agentcore dev process"
  else
    info "Local: agentcore dev, the --local containers and their run files"
    if [[ "$alive" == "1" ]]; then kill "$(cat "$pidf")" 2>/dev/null || true; fi
    if [[ -f "$pidf" ]] && can_delete_in_work; then rm -f "$pidf"; fi
    if [[ "$ALL" == "1" ]]; then [[ "$alive" == "1" ]] && td_removed "agentcore dev process" || td_none "agentcore dev process"; fi
  fi
  # --local containers
  if docker_ready; then
    names="$(with_timeout 10 docker ps -a --format '{{.Names}}' 2>/dev/null || true)"
    for c in r043-local-1-github-only r043-local-2-plus-example; do
      have=0; printf '%s\n' "$names" | grep -qx "$c" && have=1
      # Remove only a container this demo labelled; a same-named container made by anything else is left alone.
      if [[ "$have" == "1" && "$(with_timeout 10 docker inspect -f '{{index .Config.Labels "demo"}}' "$c" 2>/dev/null)" != "${CONTAINER_LABEL#demo=}" ]]; then
        if [[ "$CHECK" == "1" ]]; then td_found "Docker container $c (no R043 label: not removed by this script)"
        else left "Docker container $c has no R043 label, so this script did not remove it" "If it is yours: docker rm -f $c"; fi
        continue
      fi
      if [[ "$CHECK" == "1" ]]; then
        [[ "$have" == "1" ]] && td_found "Docker container $c" || td_none "Docker container $c"
      else
        [[ "$have" == "1" ]] && with_timeout 30 docker rm -f "$c" >/dev/null 2>&1 || true
        if [[ "$ALL" == "1" ]]; then
          if [[ "$have" == "0" ]]; then td_none "Docker container $c"
          elif with_timeout 10 docker ps -a --format '{{.Names}}' 2>/dev/null | grep -qx "$c"; then
            left "Docker container $c" "docker rm -f $c"
          else td_removed "Docker container $c"; fi
        fi
      fi
    done
  elif [[ "$REPORTING" == "1" ]]; then
    left "could not check local Docker containers for R043 (Docker not running)" "Start Docker Desktop, then: $(td_cmd --all --yes)"
  fi
  # run files
  have="$(local_files)"
  if [[ "$CHECK" == "1" ]]; then
    [[ -n "$have" ]] && td_found "local run files in $WORK (local-run/, invoke-*, logs)" || td_none "local run files in $WORK"
  else
    if can_delete_in_work; then
      [[ -d "$WORK/local-run" ]] && find "$WORK/local-run" -mindepth 1 -delete 2>/dev/null; [[ -d "$WORK/local-run" ]] && rmdir "$WORK/local-run" 2>/dev/null || true
      rm -f "$WORK"/invoke-*.txt "$WORK"/invoke-*.reply "$WORK/runtime-logs.txt" "$WORK/agentcore-dev.log" "$WORK/build.log"
      if [[ "$ALL" == "1" ]]; then [[ -n "$have" ]] && td_removed "local run files in $WORK" || td_none "local run files in $WORK"; fi
      ok "Local parts removed"
    else
      left "work_dir $WORK was not made by this demo (no $WORK_MARKER), so nothing in it was deleted" "Check the folder, then delete the R043 files yourself"
    fi
  fi
}

# ---------------------------------------------------------------- AWS
stack_status() { aws cloudformation describe-stacks --stack-name "$1" --query 'Stacks[0].StackStatus' --output text 2>/dev/null || echo NONE; }
lg_exists() { local n; n="$(aws logs describe-log-groups --log-group-name-prefix "$1" --query "logGroups[?logGroupName=='$1'].logGroupName" --output text 2>/dev/null || true)"; [[ -n "$n" && "$n" != "None" ]]; }
add_group() { case " $GROUPS_LIST " in *" $1 "*) ;; *) GROUPS_LIST="$GROUPS_LIST $1" ;; esac; }

# report_kind DESC IDS DELETE_CMD_PREFIX -> after the stack is gone, IDS is what is still there
report_kind() {
  local desc="$1" ids="$2" cmdp="$3" id steps=""
  ids="$(printf '%s' "$ids" | tr '\t\n' '  ' | sed 's/None//g; s/^ *//; s/ *$//')"
  if [[ -z "$ids" ]]; then td_none "$desc in $REGION"; return 0; fi
  if [[ "$CHECK" == "1" ]]; then td_found "$desc in $REGION: $ids"; return 0; fi
  for id in $ids; do steps="${steps:+$steps; }$cmdp$id"; done
  left "$desc still in $REGION: $ids" "$steps; then: $(td_cmd --check)"
}

kms_report() { # the ECR repository's KMS key: AWS KMS deletes it itself after the stack is gone
  local k line mgr st desc del lp found=0
  lp="$(printf '%s' "$PROJECT" | tr '[:upper:]' '[:lower:]')"
  for k in $(aws kms list-keys --query 'Keys[].KeyId' --output text 2>/dev/null); do
    line="$(aws kms describe-key --key-id "$k" --query 'KeyMetadata.[KeyManager,KeyState,Description,DeletionDate]' --output text 2>/dev/null)" || continue
    IFS=$'\t' read -r mgr st desc del <<<"$line"
    [[ "$mgr" == "CUSTOMER" && "${desc:-}" == "ECR encryption key for ${lp}/"* ]] || continue
    found=1
    if [[ "$st" == "PendingDeletion" ]]; then
      td_kept "KMS key $k in $REGION (ECR encryption key, pending deletion on ${del:-?})" "AWS KMS deletes it by itself 30 days after the stack removed the repository; it cannot be deleted sooner"
    elif [[ "$STACK_NOW" != "NONE" ]]; then
      td_none "stray KMS key (the stack's own key $k is removed with the stack)"
    else
      left "KMS key $k in $REGION (ECR encryption key, state $st)" "aws kms schedule-key-deletion --region $REGION$PROFARG --key-id $k --pending-window-in-days 7"
    fi
  done
  [[ "$found" == "1" ]] || td_none "KMS key for the ECR repository ($lp/*) in $REGION"
}

aws_part() {
  local lp skipped rtype rid g
  lp="$(printf '%s' "$PROJECT" | tr '[:upper:]' '[:lower:]')"
  LEFT0=$LEFT
  aws_env
  if ! aws sts get-caller-identity --query Account --output text >/dev/null 2>&1; then
    [[ "$REPORTING" == "1" ]] || die "Not signed in to AWS, so the deployment could not be checked. Sign in and run ./teardown.sh again."
    left "could not check the AWS deployment of $STACK in $REGION (not signed in to AWS)" "Sign in to AWS (for example: aws login), then: $(td_cmd --all --yes)"
    return 0
  fi
  load_state
  GROUPS_LIST=""
  STACK_NOW="$(stack_status "$STACK")"
  # Ownership: only a stack whose ID run.sh recorded when it deployed is removed. A stack with the same name
  # that this demo did not create is reported and left alone.
  STACK_OWNED=1
  if [[ "$STACK_NOW" != "NONE" ]]; then
    LIVE_STACK_ID="$(aws cloudformation describe-stacks --stack-name "$STACK" --query 'Stacks[0].StackId' --output text)"
    if [[ -z "$STACK_ID" || "$STACK_ID" != "$LIVE_STACK_ID" ]]; then STACK_OWNED=0; fi
  fi
  if [[ "$STACK_NOW" != "NONE" && "$STACK_OWNED" == "1" ]]; then
    # Record the IDs before the stack and its outputs are deleted (kept from run.sh if it recorded them).
    STACK_ID="$(aws cloudformation describe-stacks --stack-name "$STACK" --query 'Stacks[0].StackId' --output text)"
    RUNTIME_ID="$(aws cloudformation describe-stacks --stack-name "$STACK" --query "Stacks[0].Outputs[?ExportName=='$STACK-agent-RuntimeId'].OutputValue" --output text)"
    CODEBUILD_PROJECT="$(aws cloudformation describe-stack-resources --stack-name "$STACK" --query "StackResources[?ResourceType=='AWS::CodeBuild::Project'].PhysicalResourceId" --output text)"
    if [[ "$CHECK" != "1" ]]; then
      printf 'STACK_ID=%q\nRUNTIME_ID=%q\nCODEBUILD_PROJECT=%q\nREGION=%q\n' "$STACK_ID" "$RUNTIME_ID" "$CODEBUILD_PROJECT" "$REGION" >"$STATE_FILE"
    fi
  fi
  [[ "$RUNTIME_ID" == "None" ]] && RUNTIME_ID=""
  [[ "$CODEBUILD_PROJECT" == "None" ]] && CODEBUILD_PROJECT=""

  if [[ "$STACK_NOW" != "NONE" && "$STACK_OWNED" == "0" ]]; then
    if [[ "$CHECK" == "1" ]]; then td_found "CloudFormation stack $STACK in $REGION ($STACK_NOW) that this demo did not create (stack ID not in $STATE_FILE); not removed by this script"
    else left "CloudFormation stack $STACK in $REGION exists but this demo did not create it (its ID is not in $STATE_FILE), so it was not removed" "Review it; if it is yours, remove it yourself (stack name $STACK, Region $REGION)"; fi
  elif [[ "$CHECK" == "1" ]]; then
    if [[ "$STACK_NOW" == "NONE" ]]; then td_none "CloudFormation stack $STACK in $REGION"
    else td_found "CloudFormation stack $STACK in $REGION ($STACK_NOW): the AgentCore Runtime, gateway, memory, ECR repository and CodeBuild project"; fi
  elif [[ "$STACK_NOW" != "NONE" ]]; then
    info "Deleting $STACK ($STACK_ID)"
    if [[ -f "$PROJ_DIR/agentcore/agentcore.json" ]]; then
      (cd "$PROJ_DIR" && agentcore remove all --yes >&2 && agentcore deploy --yes --region "$REGION" >&2) \
        || warn "agentcore could not remove the stack; falling back to CloudFormation"
    fi
    if [[ "$(stack_status "$STACK")" != "NONE" ]]; then
      aws cloudformation delete-stack --stack-name "$STACK" || true
      info "Waiting for CloudFormation to delete the stack"
      aws cloudformation wait stack-delete-complete --stack-name "$STACK_ID" || true
    fi
    if [[ "$(stack_status "$STACK")" == "NONE" ]]; then ok "Stack deleted"; td_removed "CloudFormation stack $STACK in $REGION"
    else left "CloudFormation stack $STACK in $REGION is still there" "$(td_cmd --all --yes)"; fi
  elif [[ -n "$STACK_ID" ]]; then
    log "  $STACK is already gone; finishing the cleanup recorded in $STATE_FILE"
    td_none "CloudFormation stack $STACK in $REGION"
  else
    ok "Nothing deployed: no stack $STACK in $REGION"
    td_none "CloudFormation stack $STACK in $REGION"
  fi

  # Log groups: the stack's own, plus the ones CloudFormation kept (looked up by stack ID; a name can match more than one deleted stack).
  if [[ "$STACK_NOW" != "NONE" && "$STACK_OWNED" == "1" && -n "$STACK_ID" ]]; then
    for g in $(aws cloudformation describe-stack-resources --stack-name "$STACK" --query "StackResources[?ResourceType=='AWS::Lambda::Function'].PhysicalResourceId" --output text 2>/dev/null); do
      [[ "$g" == "None" ]] || add_group "/aws/lambda/$g"
    done
  fi
  if [[ -n "$STACK_ID" ]]; then
    skipped="$(aws cloudformation list-stack-resources --stack-name "$STACK_ID" \
      --query "StackResourceSummaries[?ResourceStatus=='DELETE_SKIPPED'].[ResourceType,PhysicalResourceId]" --output text 2>/dev/null || true)"
    while IFS=$'\t' read -r rtype rid; do
      [[ -z "${rtype:-}" ]] && continue
      if [[ "$rtype" == "AWS::Logs::LogGroup" ]]; then add_group "$rid"; elif [[ "$CHECK" != "1" ]]; then warn "Kept by CloudFormation, not removed here: $rtype $rid"; fi
    done <<<"$skipped"
  fi
  [[ -n "$RUNTIME_ID" ]] && add_group "/aws/bedrock-agentcore/runtimes/$RUNTIME_ID-DEFAULT"
  [[ -n "$CODEBUILD_PROJECT" ]] && add_group "/aws/codebuild/$CODEBUILD_PROJECT"
  if [[ -z "${GROUPS_LIST// /}" ]]; then
    [[ "$REPORTING" == "1" ]] && td_none "log groups left by the stack, Runtime or CodeBuild project in $REGION (none recorded)"
  fi
  for g in $GROUPS_LIST; do
    if [[ "$CHECK" == "1" ]]; then
      if lg_exists "$g"; then td_found "log group $g in $REGION"; else td_none "log group $g in $REGION"; fi
    else
      if aws logs delete-log-group --log-group-name "$g" 2>/dev/null; then log "  deleted log group $g"; td_removed "log group $g in $REGION"
      else
        log "  log group $g: already gone"
        if lg_exists "$g"; then left "log group $g in $REGION" "aws logs delete-log-group --region $REGION$PROFARG --log-group-name $g"; else td_none "log group $g in $REGION"; fi
      fi
    fi
  done

  # Nothing left behind outside the stack (check: only meaningful when there is no stack)
  [[ "$CHECK" == "1" ]] && info "Looking for stray resources in $REGION" || info "Checking that nothing is left in $REGION"
  local ids rc
  if [[ "$CHECK" != "1" || "$STACK_NOW" == "NONE" ]]; then
    ids="$(aws bedrock-agentcore-control list-agent-runtimes --query "agentRuntimes[?starts_with(agentRuntimeName, '${PROJECT}_')].agentRuntimeId" --output text 2>/dev/null)" || ids=""
    [[ -n "$ids" && "$ids" != "None" ]] && warn "Runtime(s) named ${PROJECT}_* remain: $ids"
    report_kind "AgentCore Runtime named ${PROJECT}_*" "$ids" "aws bedrock-agentcore-control delete-agent-runtime --region $REGION$PROFARG --agent-runtime-id "
    ids="$(aws bedrock-agentcore-control list-gateways --query "items[?starts_with(name, '${PROJECT}-')].gatewayId" --output text 2>/dev/null)" || ids=""
    report_kind "AgentCore gateway named ${PROJECT}-*" "$ids" "aws bedrock-agentcore-control delete-gateway --region $REGION$PROFARG --gateway-identifier "
    ids="$(aws ecr describe-repositories --query "repositories[?starts_with(repositoryName, '${lp}/')].repositoryName" --output text 2>/dev/null)" || ids=""
    report_kind "ECR repository named ${lp}/*" "$ids" "aws ecr delete-repository --force --region $REGION$PROFARG --repository-name "
    ids="$(aws bedrock-agentcore-control list-memories --query "memories[?starts_with(id, '${PROJECT}_')].id" --output text 2>/dev/null)" || ids=""
    report_kind "AgentCore memory ${PROJECT}_*" "$ids" "aws bedrock-agentcore-control delete-memory --region $REGION$PROFARG --memory-id "
    # (memories can take a few minutes to finish deleting; rerunning picks up where it stopped)
  fi
  [[ -n "$RUNTIME_ID" && "$CHECK" != "1" ]] && lg_exists "/aws/bedrock-agentcore/runtimes/$RUNTIME_ID" && warn "Runtime log group for $RUNTIME_ID remains"
  kms_report

  if [[ "$CHECK" == "1" ]]; then
    if [[ -f "$STATE_FILE" ]]; then td_found "recorded deploy state $STATE_FILE"; else td_none "recorded deploy state file"; fi
    return 0
  fi
  if [[ "$LEFT" == "$LEFT0" ]]; then
    ok "Nothing left from $STACK"
    if [[ -f "$STATE_FILE" ]]; then rm -f "$STATE_FILE"; [[ "$ALL" == "1" ]] && td_removed "recorded deploy state $STATE_FILE"; fi
    # The project spec is now empty (remove all); start from a fresh project next time.
    if can_delete_in_work && proj_dir_is_safe; then find "$PROJ_DIR" -depth -delete 2>/dev/null; log "  removed the local project $PROJ_DIR"; fi
  else
    warn "Run ./teardown.sh again in a few minutes; it picks up where it stopped ($STATE_FILE)."
  fi
  log "  Note: the ECR repository's KMS key stays in 'Pending deletion' for 30 days, then AWS KMS deletes it."
}

# ---------------------------------------------------------------- cache (--purge / --all)
cache_part() {
  local d had=0 remain=0 whole=0
  [[ -d "$WORK" ]] && had=1
  case "$WORK" in */sample-reinvent-recap-2026/r043) whole=1 ;; esac
  if [[ "$CHECK" != "1" && "$had" == "1" ]] && ! work_is_ours; then
    left "local cache $WORK was not made by this demo (no $WORK_MARKER), so nothing in it was deleted" "Check the folder, then delete the R043 files yourself"
    return 0
  fi
  if [[ "$CHECK" == "1" ]]; then
    if [[ "$had" == "1" ]]; then td_found "local cache $WORK ($(dir_size "$WORK"): AgentCore CLI, Box downloads, project)"; else td_none "local cache $WORK"; fi
    return 0
  fi
  if [[ "$ALL" == "1" && "$LEFT" != "$LEFT0" ]]; then
    [[ "$had" == "1" ]] && left "local cache $WORK is kept: it holds the deploy record and the AgentCore CLI needed to finish the AWS cleanup" "$(td_cmd --all --yes)"
    return 0
  fi
  if [[ "$ALL" == "1" && "$whole" == "1" ]]; then
    [[ "$had" == "1" ]] && { find "$WORK" -depth -delete 2>/dev/null || true; log "  removed $WORK"; }
  else
    for d in "$WORK/agentcore-cli" "$BOX_LINUX" "$WORK/project"; do
      if [[ -d "$d" ]]; then find "$d" -depth -delete 2>/dev/null || true; log "  removed $d"; fi
    done
  fi
  if [[ "$ALL" == "1" ]]; then
    for d in "$WORK/agentcore-cli" "$BOX_LINUX" "$WORK/project"; do [[ -e "$d" ]] && remain=1; done
    [[ "$whole" == "1" && -e "$WORK" ]] && remain=1
    if [[ "$remain" == "1" ]]; then left "local cache $WORK" "find \"$WORK\" -depth -delete"
    elif [[ "$had" == "1" ]]; then td_removed "local cache $WORK"
    else td_none "local cache $WORK"; fi
  fi
  return 0
}

# ---------------------------------------------------------------- run
local_part
[[ "$LOCAL_ONLY" == "1" && "$REPORTING" == "0" ]] && exit 0
aws_part
if [[ "$PURGE" == "1" || "$CHECK" == "1" ]]; then cache_part; fi
[[ "$REPORTING" == "1" ]] && exit 0
[[ "$LEFT" == "0" ]] && ok "Teardown complete." || exit 1
