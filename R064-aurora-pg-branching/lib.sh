#!/usr/bin/env bash
# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
# Shared settings and helpers for the R064 scripts. Source it; do not execute it. Expects HERE.
# shellcheck source=../_shared/lib/common.sh
source "$HERE/../_shared/lib/common.sh"
if [[ -z "${CONFIG_FILE:-}" && -f "$HERE/config.yaml" ]]; then CONFIG_FILE="$HERE/config.yaml"; fi
export CONFIG_FILE

PREFIX="$(cfg_get name_prefix r064-brn)"
CLUSTER="$PREFIX-parent"
WRITER="$PREFIX-writer"
SUBNET_GROUP="$PREFIX-subnets"
ENGINE_VERSION="$(cfg_get engine_version 17.11)"
DB_NAME="$(cfg_get database demo)"
BRANCH_TTL="$(cfg_get branch_ttl_seconds 3600)"       # the minimum the preview allows
BRANCH_MAX_ACU="$(cfg_get branch_max_acu 2)"
PARENT_MAX_ACU="$(cfg_get parent_max_acu 2)"
EMULATOR_PORT="$(cfg_get emulator_port 9297)"
# Config values end up in resource names, JMESPath queries, paths and $(( )) arithmetic, so only plain values pass.
valid_name() { [[ "$2" =~ ^[a-z][a-z0-9-]{0,30}$ ]] || die "$1 must match ^[a-z][a-z0-9-]{0,30}\$ (got '$2')"; }
valid_name name_prefix "$PREFIX"
[[ "$EMULATOR_PORT" =~ ^[0-9]{1,5}$ ]] || die "emulator_port must be digits (got '$EMULATOR_PORT')"
[[ "$BRANCH_TTL" =~ ^[0-9]{1,7}$ ]] || die "branch_ttl_seconds must be digits (got '$BRANCH_TTL')"
for acu in "$BRANCH_MAX_ACU" "$PARENT_MAX_ACU"; do
  [[ "$acu" =~ ^[0-9]{1,3}(\.[05])?$ ]] || die "branch_max_acu and parent_max_acu must be a number such as 2 or 2.5 (got '$acu')"
done
# The parent is encrypted at rest unless config.yaml says storage_encrypted: false (a preview workaround, see README).
STORAGE_ENCRYPTED="$(cfg_get storage_encrypted true)"
case "$STORAGE_ENCRYPTED" in true|false) ;; *) die "storage_encrypted must be true or false" ;; esac
# SHA-256 of the RDS CA bundle the runner packs to verify the database certificate (checked 2026-12-09; AWS rotates it).
RDS_CA_SHA256="$(cfg_get rds_ca_sha256 90a6f1a7978a1b1b096dca6c57511ca48d3b8cf052f8e704baf358f34ea2f21b)"
OWNER_VALUE="reinvent-2026-recap"   # value of the demo=<value> tag on everything this demo creates
DB_SG_NAME="$PREFIX-db-sg"          # database: ingress 5432 from the runner group only
SQL_SG_NAME="$PREFIX-sql-sg"        # runner: no ingress; egress 5432 to the database, 443 to the endpoint group
VPCE_SG_NAME="$PREFIX-vpce-sg"      # Secrets Manager endpoint: ingress 443 from the runner group only
VPCE_NAME="$PREFIX-secrets-vpce"    # Name tag of that endpoint
export AWS_PAGER=""

use_real_aws() {
  leave_emulator_env
  local profile
  profile="${PROFILE_FLAG:-$(cfg_get profile "")}"
  [[ -n "$profile" ]] && export AWS_PROFILE="$profile"
  # Branching preview Regions: us-east-2 (Ohio), eu-central-1 (Frankfurt), ap-south-1 (Mumbai)
  export AWS_REGION="${REGION_FLAG:-$(cfg_get region us-east-2)}"
  export AWS_DEFAULT_REGION="$AWS_REGION"
}

use_emulator() {
  emulator_healthy "$EMULATOR_PORT" || EMULATOR_ENDPOINT_PORTS=4 "$HERE/../_shared/emulator/start-emulator.sh" "$EMULATOR_PORT"
  # shellcheck source=../_shared/emulator/emulator-env.sh
  source "$HERE/../_shared/emulator/emulator-env.sh" "$EMULATOR_PORT"
}

RUNNER="$PREFIX-sql"
RUNNER_ROLE="$PREFIX-sql-role"
LOG_GROUP="/aws/lambda/$RUNNER"     # created by setup.sh with 7-day retention, deleted by teardown.sh
# Holds env.json (secret ARN, hosts) and query results. The name stays fixed so teardown can find it, so refuse a
# folder someone else made or a symlink, and keep it private to this user.
SCRATCH="${TMPDIR:-/tmp}/$PREFIX-run"
(umask 077; mkdir -p "$SCRATCH")
[[ -d "$SCRATCH" && ! -L "$SCRATCH" && -O "$SCRATCH" ]] || die "$SCRATCH is a symlink or not owned by you. Remove it, then rerun."
chmod 700 "$SCRATCH"

# confirm_account WHAT -> prints the account and Region, then asks [y/N] unless YES=1
confirm_account() {
  local account ans
  account="$(aws sts get-caller-identity --query Account --output text)" || die "Not signed in to AWS."
  info "Account $account, Region $AWS_REGION${AWS_PROFILE:+, profile $AWS_PROFILE}"
  [[ "${YES:-0}" == "1" ]] && return 0
  read -r -p "$1 in this account and Region? [y/N] " ans || true   # EOF (no terminal) leaves ans empty: no
  [[ "$ans" == "y" || "$ans" == "Y" ]] || die "Stopped, nothing changed."
}

# runner_env ARG... -> merge settings into the runner's environment (see lambda/payload.py env) and wait for the update.
# The runner reads its secret ARN, database name and host table from here, so a caller cannot choose any of them.
runner_env() {
  local cur
  cur="$(aws lambda get-function-configuration --function-name "$RUNNER" --query 'Environment.Variables' --output json)"
  printf '%s' "$cur" | python3 "$HERE/lambda/payload.py" env "$@" > "$SCRATCH/env.json"
  aws lambda update-function-configuration --function-name "$RUNNER" --environment "file://$SCRATCH/env.json" >/dev/null
  aws lambda wait function-updated-v2 --function-name "$RUNNER"
}

# register_host NAME HOST -> lets the runner connect to HOST when asked for target NAME ("parent" or a branch name)
register_host() { runner_env "host:$1=$2"; }

# sqlx TARGET (-c SQL | -f FILE) -> runs through the in-VPC runner; prints the first cell of the last statement.
# TARGET is "parent" or a branch name. The request carries SQL text only: no host, user or password.
sqlx() {
  local target="$1" flag="$2" arg="$3"
  python3 "$HERE/lambda/payload.py" build "$target" "$flag" "$arg" > "$SCRATCH/req.json"
  aws lambda invoke --function-name "$RUNNER" --cli-binary-format raw-in-base64-out \
    --payload "fileb://$SCRATCH/req.json" "$SCRATCH/resp.json" >/dev/null
  python3 "$HERE/lambda/payload.py" cell "$SCRATCH/resp.json"
}

# branch_field BRANCH_NAME QUERY
branch_field() {
  aws rds describe-branches --db-cluster-identifier "$CLUSTER" --branch-name "$1" --query "$2" --output text
}

# branch_sg_check BRANCH_NAME -> a branch must carry the database security group (it inherits the parent's); fail if not.
branch_sg_check() {
  local want got
  want="$(aws rds describe-db-clusters --db-cluster-identifier "$CLUSTER" --query 'DBClusters[0].VpcSecurityGroups[].VpcSecurityGroupId' --output text)"
  got="$(branch_field "$1" 'Branches[0].VpcSecurityGroups[].VpcSecurityGroupId')"
  if [[ -z "$got" || "$got" == "None" ]]; then warn "The API did not report branch $1's security groups; the runner may time out if they differ from the parent's."
  elif [[ "$got" != "$want" ]]; then die "Branch $1 uses security group(s) '$got', the parent uses '$want'. The runner can only reach the parent's group."
  fi
}

wait_branch() { # wait_branch NAME -> waits until Status is available
  local n="$1" s i=0
  while [[ $i -lt 90 ]]; do
    s="$(branch_field "$n" 'Branches[0].Status')"
    [[ "$s" == "available" ]] && return 0
    sleep 5; i=$((i + 1))
  done
  die "Branch $n did not become available (last status: $s)"
}
