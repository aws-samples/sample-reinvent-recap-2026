#!/usr/bin/env bash
# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
# R064 Aurora PostgreSQL database branching (preview): test a destructive migration on a branch of the data.
#
#   ./run.sh --emulator   rehearse the control plane on AWS Emulator: cluster + instance, then probe
#                         CreateBranch / DescribeBranches / DeleteBranch (today they answer 501) and print
#                         the commands the real run uses
#   ./run.sh --real-aws   the live demo (run ./setup.sh first): parent count and schema, branch, break the
#                         branch with migrations/destructive.sql, parent unchanged, branch of the branch
#
# Options: --profile NAME, --region NAME (us-east-2, eu-central-1 or ap-south-1), --config FILE, --keep
# Branches expire on their own (TTL); ./teardown.sh --branches removes them now, ./teardown.sh everything.
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
MODE=""; KEEP=0; PROFILE_FLAG=""; REGION_FLAG=""
usage() { sed -n '4,14p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; }
while [[ $# -gt 0 ]]; do
  case "$1" in
    --emulator) MODE=emulator ;;
    --real-aws) MODE=real ;;
    --keep) KEEP=1 ;;
    --profile) PROFILE_FLAG="${2:?}"; shift ;;
    --region) REGION_FLAG="${2:?}"; shift ;;
    --config) CONFIG_FILE="${2:?}"; shift ;;
    -h|--help) usage; exit 0 ;;
    *) echo "Unknown option '$1'. Try --help." >&2; exit 2 ;;
  esac; shift
done
[[ -n "$MODE" ]] || { usage; exit 2; }
# shellcheck source=lib.sh
source "$HERE/lib.sh"
BRANCH="$(cfg_get branch_name pr-123)"
valid_name branch_name "$BRANCH"
CHILD="$BRANCH-fix"
step() { printf '\n\033[1;35m[%s]\033[0m %s\n' "$1" "$2"; }

if [[ "$MODE" == "emulator" ]]; then
  require_cmd aws docker
  STARTED=0
  emulator_healthy "$EMULATOR_PORT" || STARTED=1
  cleanup() {
    [[ "$KEEP" == "1" ]] && return 0
    [[ "$STARTED" == "1" ]] && "$HERE/../_shared/emulator/stop-emulator.sh" "$EMULATOR_PORT" >/dev/null 2>&1 || true
  }
  trap cleanup EXIT
  use_emulator
  EV="$(cfg_get emulator_engine_version 17.9)"
  step 1 "Parent cluster $CLUSTER on the Emulator (aurora-postgresql $EV, Serverless v2 0-$PARENT_MAX_ACU ACU)"
  if ! aws rds describe-db-clusters --db-cluster-identifier "$CLUSTER" >/dev/null 2>&1; then
    # Emulator-only password: this branch talks to the local Emulator, never to AWS (setup.sh lets RDS manage the real one).
    aws rds create-db-cluster --db-cluster-identifier "$CLUSTER" --engine aurora-postgresql --engine-version "$EV" \
      --master-username demoadmin --master-user-password "Emulator-only-1" --database-name "$DB_NAME" \
      --serverless-v2-scaling-configuration "MinCapacity=0,MaxCapacity=$PARENT_MAX_ACU" \
      --tags Key=demo,Value=reinvent-2026-recap >/dev/null
    aws rds create-db-instance --db-instance-identifier "$WRITER" --db-cluster-identifier "$CLUSTER" \
      --engine aurora-postgresql --db-instance-class db.serverless --tags Key=demo,Value=reinvent-2026-recap >/dev/null
  fi
  aws rds describe-db-clusters --db-cluster-identifier "$CLUSTER" \
    --query 'DBClusters[0].{Cluster:DBClusterIdentifier,Status:Status,Engine:EngineVersion,Endpoint:Endpoint,Port:Port}' --output table
  step 2 "Branch operations"
  for op in "describe-branches --db-cluster-identifier $CLUSTER" \
            "create-branch --branch-name $BRANCH --source-db-cluster-identifier $CLUSTER --ttl-seconds 7200" ; do
    # shellcheck disable=SC2086
    if out="$(aws rds $op 2>&1)"; then ok "aws rds $op"; printf '%s\n' "$out" | head -20
    else
      case "$out" in *NotImplemented*) warn "aws rds ${op%% *}: 501 NotImplemented on the Emulator (real AWS only)" ;;
        *) warn "aws rds ${op%% *}: $out" ;; esac
    fi
  done
  step 3 "On real AWS the demo continues with (./run.sh --real-aws):"
  cat <<EOF
  aws rds create-branch --branch-name $BRANCH --source-db-cluster-identifier $CLUSTER --ttl-seconds 7200 \\
      --scaling-configuration MaxCapacity=$BRANCH_MAX_ACU,SecondsUntilAutoPause=300 --tags Key=demo,Value=reinvent-2026-recap
  aws rds describe-branches --db-cluster-identifier $CLUSTER --branch-name $BRANCH
  (run migrations/destructive.sql on the branch endpoint, re-query the parent)
  aws rds create-branch --branch-name $CHILD --source-db-cluster-identifier $CLUSTER --source-branch-name $BRANCH   # no TTL: expires with its source
  aws rds delete-branch --branch-arn <branch-arn>
EOF
  ok "Rehearsal done: cluster lifecycle runs on the Emulator; branching needs real AWS (preview Regions)."
  exit 0
fi

# ---- real AWS
use_real_aws
require_cmd aws python3
aws rds describe-db-clusters --db-cluster-identifier "$CLUSTER" >/dev/null 2>&1 || die "No cluster $CLUSTER in $AWS_REGION. Run ./setup.sh first."
PARENT_ENCRYPTED="$(aws rds describe-db-clusters --db-cluster-identifier "$CLUSTER" --query 'DBClusters[0].StorageEncrypted' --output text)"
COLS="select string_agg(column_name, ', ' order by ordinal_position) from information_schema.columns where table_name='orders'"
STATUS_MIX="select string_agg(status || '=' || n, ' ') from (select status, count(*) n from orders group by status order by status) s"

step 1 "Parent ($CLUSTER) before"
P_COUNT="$(sqlx parent -c "select count(*) from orders")"
P_COLS="$(sqlx parent -c "$COLS")"
printf '  rows:    %s\n  columns: %s\n  status:  %s\n' "$P_COUNT" "$P_COLS" "$(sqlx parent -c "$STATUS_MIX")"

step 2 "Create branch $BRANCH (copy-on-write, its own serverless compute and endpoint)"
EXISTS="$(aws rds describe-branches --db-cluster-identifier "$CLUSTER" --query "length(Branches[?BranchName=='$BRANCH'])" --output text)"
[[ "$EXISTS" == "0" ]] || die "Branch $BRANCH already exists. Run ./teardown.sh --branches or set branch_name in config.yaml."
T0=$(date +%s)
if ! out="$(aws rds create-branch --branch-name "$BRANCH" --source-db-cluster-identifier "$CLUSTER" --ttl-seconds "$((BRANCH_TTL * 2))" \
  --scaling-configuration "MaxCapacity=$BRANCH_MAX_ACU,SecondsUntilAutoPause=300" \
  --tags Key=demo,Value=reinvent-2026-recap --query 'Branch.[BranchName,Status,TtlSeconds]' --output text 2>&1)"; then
  case "$out" in
    *InvalidBranchSource*) [[ "$PARENT_ENCRYPTED" == "True" ]] \
      && die "$out
The preview rejected this encrypted parent (it did on 2026-12-07). To run the demo anyway with synthetic data only: set storage_encrypted: false in config.yaml, then ./teardown.sh and ./setup.sh." ;;
  esac
  die "$out"
fi
printf '%s\n' "$out"
wait_branch "$BRANCH"
branch_sg_check "$BRANCH"
info "available after $(( $(date +%s) - T0 ))s"
aws rds describe-branches --db-cluster-identifier "$CLUSTER" --branch-name "$BRANCH" \
  --query 'Branches[0].{Branch:BranchName,Status:Status,TTL:TtlSeconds,Expires:BranchExpiryTime,Endpoint:Endpoint}' --output table
register_host "$BRANCH" "$(branch_field "$BRANCH" 'Branches[0].Endpoint')"

step 3 "Run the destructive migration on the branch"
sed -n '/^[^-;]/p' "$HERE/migrations/destructive.sql" | sed 's/^/  sql> /'
sqlx "$BRANCH" -f "$HERE/migrations/destructive.sql" >/dev/null
printf '  branch rows:    %s\n  branch columns: %s\n  branch status:  %s\n' \
  "$(sqlx "$BRANCH" -c "select count(*) from orders")" "$(sqlx "$BRANCH" -c "$COLS")" "$(sqlx "$BRANCH" -c "$STATUS_MIX")"

step 4 "Parent after"
P2_COUNT="$(sqlx parent -c "select count(*) from orders")"
P2_COLS="$(sqlx parent -c "$COLS")"
printf '  rows:    %s\n  columns: %s\n  status:  %s\n' "$P2_COUNT" "$P2_COLS" "$(sqlx parent -c "$STATUS_MIX")"
if [[ "$P_COUNT" == "$P2_COUNT" && "$P_COLS" == "$P2_COLS" ]]; then ok "Parent unchanged: same row count and schema"
else die "Parent changed (before $P_COUNT / $P_COLS, after $P2_COUNT / $P2_COLS)"; fi

step 5 "Branch of the branch: $CHILD from $BRANCH (one child level; it expires with its source)"
# No --ttl-seconds here: the API rejects TtlSeconds together with SourceBranchName (verified in the preview).
aws rds create-branch --branch-name "$CHILD" --source-db-cluster-identifier "$CLUSTER" --source-branch-name "$BRANCH" \
  --scaling-configuration "MaxCapacity=$BRANCH_MAX_ACU,SecondsUntilAutoPause=300" \
  --tags Key=demo,Value=reinvent-2026-recap --query 'Branch.[BranchName,Status,TtlSeconds]' --output text
wait_branch "$CHILD"
branch_sg_check "$CHILD"
register_host "$CHILD" "$(branch_field "$CHILD" 'Branches[0].Endpoint')"
printf '  %s columns: %s (it starts from the broken branch, not the parent)\n' "$CHILD" "$(sqlx "$CHILD" -c "$COLS")"
aws rds describe-branches --db-cluster-identifier "$CLUSTER" \
  --query 'Branches[].{Branch:BranchName,Source:SourceArn,Status:Status,TTL:TtlSeconds}' --output table

step 6 "Clean up"
log "  Remove the branches now with ./teardown.sh --branches (child first), or let their TTL delete them."
ok "Demo done."
