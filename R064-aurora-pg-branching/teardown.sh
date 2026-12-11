#!/usr/bin/env bash
# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
# Remove what the demo created. Idempotent.
#   ./teardown.sh              real AWS: branches (children first), the SQL runner Lambda and its role,
#                              the Secrets Manager endpoint, the writer instance, the cluster (no final snapshot;
#                              its managed secret goes with it), the subnet group and the three security groups,
#                              then lists what is left. Anything without the demo=reinvent-2026-recap tag is left alone.
#   ./teardown.sh --branches   real AWS: only the branches (reset between runs)
#   ./teardown.sh --emulator   stop this demo's Emulator container
#   ./teardown.sh --check      read-only: report what exists (every r064-* set in the Region, local files, Emulator)
#   ./teardown.sh --all --yes  everything: every r064-* set of resources (a stopped cluster is started
#                              first, because Aurora cannot delete a stopped cluster), the Emulator and local files
# Options: --profile NAME, --region NAME, --config FILE, --yes (skip the account/Region prompt of the default and --all)
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
WHAT=all; PROFILE_FLAG=""; REGION_FLAG=""; CHECK=0; ALL=0; YES=0
while [[ $# -gt 0 ]]; do
  case "$1" in
    --branches) WHAT=branches ;;
    --emulator) WHAT=emulator ;;
    --check) CHECK=1 ;;
    --all) ALL=1 ;;
    --yes) YES=1 ;;
    --profile) PROFILE_FLAG="${2:?}"; shift ;;
    --region) REGION_FLAG="${2:?}"; shift ;;
    --config) CONFIG_FILE="${2:?}"; shift ;;
    -h|--help) sed -n '4,14p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "Unknown option '$1'. Try --help." >&2; exit 2 ;;
  esac; shift
done
[[ "$CHECK" == "1" && "$ALL" == "1" ]] && { echo "Use either --check or --all, not both." >&2; exit 2; }
# shellcheck source=lib.sh
source "$HERE/lib.sh"
td_init "$HERE"

if [[ "$WHAT" == "emulator" && "$CHECK" == "0" && "$ALL" == "0" ]]; then
  "$HERE/../_shared/emulator/stop-emulator.sh" "$EMULATOR_PORT" || true
  ok "Emulator on port $EMULATOR_PORT stopped"; exit 0
fi

use_real_aws
PROFARG=""; [[ -n "${AWS_PROFILE:-}" ]] && PROFARG=" --profile $AWS_PROFILE"
RA="--region $AWS_REGION$PROFARG"

# ---------------------------------------------------------------- helpers
with_timeout() { local s="$1"; shift; perl -e 'alarm shift; exec @ARGV' "$s" "$@"; }   # macOS has no `timeout`
docker_ready() { command -v docker >/dev/null 2>&1 && with_timeout 10 docker info >/dev/null 2>&1; }
set_prefix() { # one set of this demo's resources is named <prefix>-*
  PREFIX="$1"; CLUSTER="$PREFIX-parent"; WRITER="$PREFIX-writer"; SUBNET_GROUP="$PREFIX-subnets"
  RUNNER="$PREFIX-sql"; RUNNER_ROLE="$PREFIX-sql-role"; LOG_GROUP="/aws/lambda/$RUNNER"; SCRATCH="${TMPDIR:-/tmp}/$PREFIX-run"
  DB_SG_NAME="$PREFIX-db-sg"; SQL_SG_NAME="$PREFIX-sql-sg"; VPCE_SG_NAME="$PREFIX-vpce-sg"; VPCE_NAME="$PREFIX-secrets-vpce"
}
q_branches() { # q_branches FILTER -> ARNs of this cluster's branches matching a JMESPath filter
  aws rds describe-branches --db-cluster-identifier "$CLUSTER" --query "Branches[$1].BranchArn" --output text 2>/dev/null | tr '\t' '\n' | grep . || true
}
x_cluster() { aws rds describe-db-clusters --db-cluster-identifier "$CLUSTER" >/dev/null 2>&1; }
x_writer()  { aws rds describe-db-instances --db-instance-identifier "$WRITER" >/dev/null 2>&1; }
x_subnets() { aws rds describe-db-subnet-groups --db-subnet-group-name "$SUBNET_GROUP" >/dev/null 2>&1; }
x_lambda()  { aws lambda get-function --function-name "$RUNNER" >/dev/null 2>&1; }
x_role()    { aws iam get-role --role-name "$RUNNER_ROLE" >/dev/null 2>&1; }
x_logs()    { [[ "$(aws logs describe-log-groups --log-group-name-prefix "$LOG_GROUP" --query "length(logGroups[?logGroupName=='$LOG_GROUP'])" --output text 2>/dev/null)" == "1" ]]; }
# Ownership: this script only deletes what carries the tag demo=$OWNER_VALUE. A name that merely starts with r064- is not enough.
owned() { [[ "$1" == "1" ]]; }   # owned COUNT -> true when exactly one matching tag was found
o_cluster() { owned "$(aws rds describe-db-clusters --db-cluster-identifier "$CLUSTER" --query "length(DBClusters[0].TagList[?Key=='demo' && Value=='$OWNER_VALUE'])" --output text 2>/dev/null)"; }
o_writer()  { owned "$(aws rds describe-db-instances --db-instance-identifier "$WRITER" --query "length(DBInstances[0].TagList[?Key=='demo' && Value=='$OWNER_VALUE'])" --output text 2>/dev/null)"; }
o_subnets() {
  local arn
  arn="$(aws rds describe-db-subnet-groups --db-subnet-group-name "$SUBNET_GROUP" --query 'DBSubnetGroups[0].DBSubnetGroupArn' --output text 2>/dev/null)" || return 1
  owned "$(aws rds list-tags-for-resource --resource-name "$arn" --query "length(TagList[?Key=='demo' && Value=='$OWNER_VALUE'])" --output text 2>/dev/null)"
}
o_lambda()  { [[ "$(aws lambda get-function --function-name "$RUNNER" --query 'Tags.demo' --output text 2>/dev/null)" == "$OWNER_VALUE" ]]; }
o_role()    { [[ "$(aws iam get-role --role-name "$RUNNER_ROLE" --query "Role.Tags[?Key=='demo'].Value | [0]" --output text 2>/dev/null)" == "$OWNER_VALUE" ]]; }
o_logs() {
  local arn
  arn="$(aws logs describe-log-groups --log-group-name-prefix "$LOG_GROUP" --query "logGroups[?logGroupName=='$LOG_GROUP'].logGroupArn | [0]" --output text 2>/dev/null)" || return 1
  [[ -n "$arn" && "$arn" != "None" ]] || return 1
  [[ "$(aws logs list-tags-for-resource --resource-arn "$arn" --query 'tags.demo' --output text 2>/dev/null)" == "$OWNER_VALUE" ]]
}
sg_id()     { aws ec2 describe-security-groups --filters "Name=group-name,Values=$1" "Name=tag:demo,Values=$OWNER_VALUE" --query 'SecurityGroups[0].GroupId' --output text 2>/dev/null || echo None; }
vpce_id()   { aws ec2 describe-vpc-endpoints --filters "Name=tag:demo,Values=$OWNER_VALUE" "Name=tag:Name,Values=$VPCE_NAME" --query 'VpcEndpoints[?State!=`deleted`&&State!=`deleting`]|[0].VpcEndpointId' --output text 2>/dev/null || echo None; }
cluster_status() { aws rds describe-db-clusters --db-cluster-identifier "$CLUSTER" --query 'DBClusters[0].Status' --output text 2>/dev/null || echo none; }

# discover_prefixes -> PREFIXES: the configured one plus every r064-* set found in this Region
PREFIXES=""
add_prefix() {
  [[ "$1" =~ ^r064-[a-z0-9-]+$ ]] || return 0
  case " $PREFIXES " in *" $1 "*) ;; *) PREFIXES="$PREFIXES $1" ;; esac
}
discover_prefixes() {
  local n
  add_prefix "$PREFIX"
  for n in $(aws rds describe-db-clusters --query "DBClusters[?starts_with(DBClusterIdentifier,'r064-') && ends_with(DBClusterIdentifier,'-parent') && TagList[?Key=='demo' && Value=='reinvent-2026-recap']].DBClusterIdentifier" --output text 2>/dev/null); do add_prefix "${n%-parent}"; done
  for n in $(aws rds describe-db-subnet-groups --query "DBSubnetGroups[?starts_with(DBSubnetGroupName,'r064-') && ends_with(DBSubnetGroupName,'-subnets')].DBSubnetGroupName" --output text 2>/dev/null); do add_prefix "${n%-subnets}"; done
  for n in $(aws lambda list-functions --query "Functions[?starts_with(FunctionName,'r064-') && ends_with(FunctionName,'-sql')].FunctionName" --output text 2>/dev/null); do add_prefix "${n%-sql}"; done
  for n in $(aws iam list-roles --query "Roles[?starts_with(RoleName,'r064-') && ends_with(RoleName,'-sql-role')].RoleName" --output text 2>/dev/null); do add_prefix "${n%-sql-role}"; done
  for n in $(aws logs describe-log-groups --log-group-name-prefix /aws/lambda/r064- --query "logGroups[?ends_with(logGroupName,'-sql')].logGroupName" --output text 2>/dev/null); do n="${n#/aws/lambda/}"; add_prefix "${n%-sql}"; done
  return 0
}

# ---------------------------------------------------------------- --check (read-only)
check_prefix() {
  local st n
  st="$(cluster_status)"
  if [[ "$st" == "none" ]]; then td_none "Aurora cluster $CLUSTER in $AWS_REGION"
  else
    case "$st" in stopped|stopping) st="$st; --all starts it first, because a stopped cluster cannot be deleted" ;; esac
    o_cluster || st="$st; NOT tagged demo=$OWNER_VALUE, teardown leaves it alone"
    td_found "Aurora cluster $CLUSTER in $AWS_REGION ($st)"
    n="$(q_branches "" | wc -l | tr -d ' ')"
    if [[ "$n" != "0" ]]; then td_found "$n branch(es) on $CLUSTER in $AWS_REGION"; else td_none "branches on $CLUSTER in $AWS_REGION"; fi
  fi
  if x_writer; then td_found "Aurora writer instance $WRITER in $AWS_REGION"; else td_none "Aurora writer instance $WRITER in $AWS_REGION"; fi
  if x_lambda; then td_found "Lambda $RUNNER in $AWS_REGION"; else td_none "Lambda $RUNNER in $AWS_REGION"; fi
  if x_role; then td_found "IAM role $RUNNER_ROLE"; else td_none "IAM role $RUNNER_ROLE"; fi
  if x_logs; then td_found "log group $LOG_GROUP in $AWS_REGION"; else td_none "log group $LOG_GROUP in $AWS_REGION"; fi
  if x_subnets; then td_found "DB subnet group $SUBNET_GROUP in $AWS_REGION"; else td_none "DB subnet group $SUBNET_GROUP in $AWS_REGION"; fi
  if [[ "$(vpce_id)" != "None" ]]; then td_found "VPC endpoint $VPCE_NAME (Secrets Manager) in $AWS_REGION"; else td_none "VPC endpoint $VPCE_NAME (Secrets Manager) in $AWS_REGION"; fi
  for n in "$DB_SG_NAME" "$SQL_SG_NAME" "$VPCE_SG_NAME"; do
    if [[ "$(sg_id "$n")" != "None" ]]; then td_found "security group $n in $AWS_REGION"; else td_none "security group $n in $AWS_REGION"; fi
  done
}

# ---------------------------------------------------------------- teardown of one set (default, --branches and --all)
# Steps a person would run by hand for the whole set (used in td_left)
hand_steps() {
  printf 'A stopped cluster cannot be deleted, so first start it (skip if it is available): aws rds start-db-cluster %s --db-cluster-identifier %s; then run: aws rds wait db-cluster-available %s --db-cluster-identifier %s; ' "$RA" "$CLUSTER" "$RA" "$CLUSTER"
  printf 'aws rds wait db-instance-available %s --db-instance-identifier %s; aws rds delete-db-instance %s --db-instance-identifier %s --skip-final-snapshot; ' "$RA" "$WRITER" "$RA" "$WRITER"
  printf 'aws rds wait db-instance-deleted %s --db-instance-identifier %s; aws rds delete-db-cluster %s --db-cluster-identifier %s --skip-final-snapshot; ' "$RA" "$WRITER" "$RA" "$CLUSTER"
  printf 'aws rds wait db-cluster-deleted %s --db-cluster-identifier %s; or rerun: %s' "$RA" "$CLUSTER" "$(td_cmd --all --yes)"
}

# report DESC EXISTS_FN HAD FOREIGN STEPS -> one td_* line for a thing this demo can create
report() {
  local desc="$1" exists="$2" had="$3" foreign="$4" steps="$5"
  if [[ "$foreign" == "1" ]]; then td_kept "$desc" "exists but is not tagged demo=$OWNER_VALUE, so it was not touched"
  elif "$exists"; then td_left "$desc" "$steps"
  elif [[ "$had" == "1" ]]; then td_removed "$desc"
  else td_none "$desc"; fi
}
x_vpce() { [[ "$(vpce_id)" != "None" ]]; }
x_sg()   { [[ "$(sg_id "$1")" != "None" ]]; }
x_sg_db() { x_sg "$DB_SG_NAME"; }; x_sg_sql() { x_sg "$SQL_SG_NAME"; }; x_sg_vpce() { x_sg "$VPCE_SG_NAME"; }

delete_sg() { # delete_sg NAME -> deletes the tagged group once nothing holds it (Lambda and endpoint network interfaces release it slowly)
  local id i=0
  id="$(sg_id "$1")"; [[ "$id" == "None" ]] && return 0
  while ! aws ec2 delete-security-group --group-id "$id" >/dev/null 2>&1; do
    i=$((i + 1)); [[ $i -ge 12 ]] && { warn "Security group $1 is still in use; run ./teardown.sh again in a few minutes."; return 0; }
    sleep 15
  done
}

teardown_prefix() {
  local arn i st started=1 id
  local had_cluster=0 had_writer=0 had_lambda=0 had_role=0 had_sg=0 had_vpce=0 had_dbsg=0 had_sqlsg=0 had_vpcesg=0 had_logs=0
  local alien_cluster=0 alien_writer=0 alien_lambda=0 alien_role=0 alien_sg=0 alien_logs=0
  # Ownership first: a resource that exists but lacks the demo tag is reported and left alone.
  if x_cluster; then if o_cluster; then had_cluster=1; else alien_cluster=1; fi; fi
  if x_writer;  then if o_writer;  then had_writer=1;  else alien_writer=1;  fi; fi
  if x_lambda;  then if o_lambda;  then had_lambda=1;  else alien_lambda=1;  fi; fi
  if x_role;    then if o_role;    then had_role=1;    else alien_role=1;    fi; fi
  if x_subnets; then if o_subnets; then had_sg=1;      else alien_sg=1;      fi; fi
  # The log group is ours when it carries the tag, or when Lambda made it for the runner we own.
  if x_logs; then if o_logs || [[ "$had_lambda" == "1" ]]; then had_logs=1; else alien_logs=1; fi; fi
  if x_vpce; then had_vpce=1; fi
  if x_sg_db; then had_dbsg=1; fi
  if x_sg_sql; then had_sqlsg=1; fi
  if x_sg_vpce; then had_vpcesg=1; fi
  info "Resources named $PREFIX-* in $AWS_REGION"
  # Aurora cannot delete a stopped cluster (or its instance): start it first and wait until it is available.
  if [[ "$WHAT" == "all" && "$had_cluster" == "1" ]]; then
    st="$(cluster_status)"
    if [[ "$st" == "stopping" ]]; then
      i=0; while [[ "$(cluster_status)" == "stopping" && $i -lt 60 ]]; do sleep 10; i=$((i + 1)); done
      st="$(cluster_status)"
    fi
    if [[ "$st" == "stopped" ]]; then
      info "Cluster $CLUSTER is stopped; starting it so it can be deleted"
      aws rds start-db-cluster --db-cluster-identifier "$CLUSTER" >/dev/null || true
    fi
    if [[ "$st" != "available" ]]; then
      aws rds wait db-cluster-available --db-cluster-identifier "$CLUSTER" || { warn "$CLUSTER did not become available"; started=0; }
    fi
    if [[ "$had_writer" == "1" && "$started" == "1" ]]; then aws rds wait db-instance-available --db-instance-identifier "$WRITER" || true; fi
  fi
  if [[ "$had_cluster" == "1" && "$started" == "1" ]] && x_cluster; then
    ROOT_ARN="$(aws rds describe-db-clusters --db-cluster-identifier "$CLUSTER" --query 'DBClusters[0].DBClusterArn' --output text)"
    # children (source is another branch) first, then first-level branches
    for arn in $(q_branches "?SourceArn!='$ROOT_ARN'") $(q_branches "?SourceArn=='$ROOT_ARN'"); do
      info "Deleting branch $arn"
      aws rds delete-branch --branch-arn "$arn" >/dev/null || warn "could not delete $arn (it may already be deleting)"
    done
    i=0
    while [[ -n "$(q_branches "")" && $i -lt 60 ]]; do sleep 10; i=$((i + 1)); done
    if [[ -z "$(q_branches "")" ]]; then ok "No branches left on $CLUSTER"
    else
      warn "Branches still deleting: $(q_branches "" | tr '\n' ' ')"
      for arn in $(q_branches ""); do td_left "branch $arn on $CLUSTER in $AWS_REGION" "aws rds delete-branch $RA --branch-arn $arn"; done
    fi
  fi
  [[ "$WHAT" == "branches" ]] && return 0

  if [[ "$had_lambda" == "1" ]]; then
    info "Deleting the runner Lambda $RUNNER"
    aws lambda delete-function --function-name "$RUNNER" || true
  fi
  if [[ "$had_logs" == "1" ]]; then
    info "Deleting the runner's log group $LOG_GROUP"
    aws logs delete-log-group --log-group-name "$LOG_GROUP" || true
  fi
  if [[ "$had_role" == "1" ]]; then
    aws iam detach-role-policy --role-name "$RUNNER_ROLE" --policy-arn arn:aws:iam::aws:policy/service-role/AWSLambdaVPCAccessExecutionRole || true
    aws iam delete-role-policy --role-name "$RUNNER_ROLE" --policy-name read-master-secret || true
    aws iam delete-role --role-name "$RUNNER_ROLE" || true
  fi
  if [[ "$had_vpce" == "1" ]]; then
    id="$(vpce_id)"
    if [[ "$id" != "None" ]]; then
      info "Deleting the Secrets Manager endpoint $VPCE_NAME"
      aws ec2 delete-vpc-endpoints --vpc-endpoint-ids "$id" >/dev/null || true
      i=0; while x_vpce && [[ $i -lt 30 ]]; do sleep 10; i=$((i + 1)); done
    fi
  fi
  if [[ "$had_writer" == "1" ]] && x_writer && [[ "$started" == "1" ]]; then
    info "Deleting the writer $WRITER"
    aws rds delete-db-instance --db-instance-identifier "$WRITER" --skip-final-snapshot >/dev/null || true
  fi
  if [[ "$had_cluster" == "1" ]] && x_cluster && [[ "$started" == "1" ]]; then
    info "Deleting the cluster $CLUSTER (no final snapshot)"
    aws rds wait db-instance-deleted --db-instance-identifier "$WRITER" || true
    aws rds delete-db-cluster --db-cluster-identifier "$CLUSTER" --skip-final-snapshot >/dev/null || true
    i=0
    while x_cluster && [[ $i -lt 90 ]]; do sleep 10; i=$((i + 1)); done
  fi
  if [[ "$had_sg" == "1" ]] && x_subnets; then
    # The Lambda's network interfaces can hold the subnets for a few minutes; the subnet group itself has no cost.
    aws rds delete-db-subnet-group --db-subnet-group-name "$SUBNET_GROUP" || warn "Subnet group busy; run ./teardown.sh again in a few minutes."
  fi
  # The three dedicated security groups (tagged and named for this prefix); the runner's group last.
  delete_sg "$DB_SG_NAME"; delete_sg "$VPCE_SG_NAME"; delete_sg "$SQL_SG_NAME"

  if [[ "$ALL" == "1" ]]; then
    report "Lambda $RUNNER in $AWS_REGION" x_lambda "$had_lambda" "$alien_lambda" "aws lambda delete-function $RA --function-name $RUNNER"
    report "log group $LOG_GROUP in $AWS_REGION" x_logs "$had_logs" "$alien_logs" "aws logs delete-log-group $RA --log-group-name $LOG_GROUP"
    report "IAM role $RUNNER_ROLE" x_role "$had_role" "$alien_role" "aws iam detach-role-policy$PROFARG --role-name $RUNNER_ROLE --policy-arn arn:aws:iam::aws:policy/service-role/AWSLambdaVPCAccessExecutionRole; aws iam delete-role-policy$PROFARG --role-name $RUNNER_ROLE --policy-name read-master-secret; aws iam delete-role$PROFARG --role-name $RUNNER_ROLE"
    report "VPC endpoint $VPCE_NAME (Secrets Manager) in $AWS_REGION" x_vpce "$had_vpce" 0 "Wait a minute, then rerun: $(td_cmd --all --yes)"
    report "Aurora writer instance $WRITER in $AWS_REGION" x_writer "$had_writer" "$alien_writer" "$(hand_steps)"
    report "Aurora cluster $CLUSTER in $AWS_REGION (with its managed secret)" x_cluster "$had_cluster" "$alien_cluster" "$(hand_steps)"
    report "DB subnet group $SUBNET_GROUP in $AWS_REGION" x_subnets "$had_sg" "$alien_sg" "Wait a few minutes, then: aws rds delete-db-subnet-group $RA --db-subnet-group-name $SUBNET_GROUP (or rerun: $(td_cmd --all --yes))"
    report "security group $DB_SG_NAME in $AWS_REGION" x_sg_db "$had_dbsg" 0 "Wait a few minutes, then rerun: $(td_cmd --all --yes)"
    report "security group $VPCE_SG_NAME in $AWS_REGION" x_sg_vpce "$had_vpcesg" 0 "Wait a few minutes, then rerun: $(td_cmd --all --yes)"
    report "security group $SQL_SG_NAME in $AWS_REGION (Lambda network interfaces can hold it for a while)" x_sg_sql "$had_sqlsg" 0 "Wait a few minutes, then rerun: $(td_cmd --all --yes)"
  fi
  return 0
}

# ---------------------------------------------------------------- local files and Emulator (--check / --all)
scratch_dirs() { local d; for d in "${TMPDIR:-/tmp}"/r064-*-run; do [[ -d "$d" ]] && printf '%s\n' "$d"; done; return 0; }
local_part() {
  local d f names have=0 name="aws-emulator-$EMULATOR_PORT" docker_ok=0 still_running=0
  # request/response files the run scripts leave in the temp folder
  for d in $(scratch_dirs); do
    if [[ -n "$(find "$d" -mindepth 1 2>/dev/null | head -n 1)" ]]; then
      if [[ "$CHECK" == "1" ]]; then td_found "run files in $d"
      else find "$d" -depth -delete 2>/dev/null || true; td_removed "run files in $d"; fi
    elif [[ "$ALL" == "1" ]]; then rmdir "$d" 2>/dev/null || true
    fi
  done
  # Emulator
  if docker_ready; then
    docker_ok=1
    names="$(with_timeout 10 docker ps --format '{{.Names}}' 2>/dev/null || true)"
    printf '%s\n' "$names" | grep -qx "$name" && have=1
    if [[ "$CHECK" == "1" ]]; then
      if [[ "$have" == "1" ]]; then td_found "Emulator container $name"; else td_none "Emulator container $name"; fi
    else
      [[ "$have" == "1" ]] && { "$HERE/../_shared/emulator/stop-emulator.sh" "$EMULATOR_PORT" >&2 || true; }
      if with_timeout 10 docker ps --format '{{.Names}}' 2>/dev/null | grep -qx "$name"; then
        still_running=1; td_left "Emulator container $name" "docker stop $name"
      elif [[ "$have" == "1" ]]; then td_removed "Emulator container $name"
      else td_none "Emulator container $name"; fi
    fi
  else
    td_left "could not check local Docker containers for R064 (Docker not running)" "Start Docker Desktop, then: $(td_cmd --all --yes)"
  fi
  local sd; sd="$(emulator_state_dir "$EMULATOR_PORT")"
  if emulator_files_present "$EMULATOR_PORT"; then
    if [[ "$CHECK" == "1" ]]; then td_found "Emulator files in $sd"
    elif [[ "$docker_ok" == "1" && "$still_running" == "0" ]]; then
      # no Emulator is running, so these are stale files from an unclean stop
      for f in emulator_credentials config ca.pem truststore.p12; do rm -f "$sd/$f"; done
      rmdir "$sd" 2>/dev/null || true
      if emulator_files_present "$EMULATOR_PORT"; then td_left "Emulator files in $sd" "rm -f \"$sd\"/emulator_credentials \"$sd\"/config \"$sd\"/ca.pem \"$sd\"/truststore.p12"
      else td_removed "stale Emulator files in $sd"; fi
    else td_left "Emulator files in $sd (could not confirm that no Emulator is running)" "Start Docker Desktop, then: $(td_cmd --all --yes)"; fi
  else td_none "Emulator files in $sd"; fi
  return 0
}

# ---------------------------------------------------------------- run
if [[ "$CHECK" == "1" || "$ALL" == "1" ]]; then
  if ! aws sts get-caller-identity --query Account --output text >/dev/null 2>&1; then
    td_left "could not check the AWS resources of R064 in $AWS_REGION (not signed in to AWS)" "Sign in to AWS (for example: aws login), then: $(td_cmd --all --yes)"
  else
    [[ "$ALL" == "1" ]] && confirm_account "Delete every r064-* set of this demo's resources (tagged demo=$OWNER_VALUE)"
    discover_prefixes
    info "Sets of resources found in $AWS_REGION to look at:$PREFIXES"
    for p in $PREFIXES; do
      set_prefix "$p"
      if [[ "$CHECK" == "1" ]]; then check_prefix; else WHAT=all; teardown_prefix; fi
    done
  fi
  local_part
  exit 0
fi

[[ "$WHAT" == "all" ]] && confirm_account "Delete the $PREFIX-* resources of this demo (tagged demo=$OWNER_VALUE)"
teardown_prefix
info "Left over with prefix $PREFIX in $AWS_REGION (expect nothing):"
aws rds describe-db-clusters --query "DBClusters[?starts_with(DBClusterIdentifier,'$PREFIX')].DBClusterIdentifier" --output text
aws rds describe-db-instances --query "DBInstances[?starts_with(DBInstanceIdentifier,'$PREFIX')].DBInstanceIdentifier" --output text
aws rds describe-db-subnet-groups --query "DBSubnetGroups[?starts_with(DBSubnetGroupName,'$PREFIX')].DBSubnetGroupName" --output text
aws lambda list-functions --query "Functions[?starts_with(FunctionName,'$PREFIX')].FunctionName" --output text
aws logs describe-log-groups --log-group-name-prefix "/aws/lambda/$PREFIX" --query 'logGroups[].logGroupName' --output text
ok "Teardown finished"
