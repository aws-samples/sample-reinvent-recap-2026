#!/usr/bin/env bash
# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
# Shared settings and helpers for the R067 scripts. Source it; do not execute it. Expects HERE.
# shellcheck source=../_shared/lib/common.sh
source "$HERE/../_shared/lib/common.sh"
if [[ -z "${CONFIG_FILE:-}" && -f "$HERE/config.yaml" ]]; then CONFIG_FILE="$HERE/config.yaml"; fi
export CONFIG_FILE

PREFIX="$(cfg_get name_prefix r067)"
CLUSTER="$PREFIX-cluster"
WRITER="$PREFIX-writer"
SUBNET_GROUP="$PREFIX-subnets"
PARAM_GROUP="$PREFIX-params"
SG_NAME="$PREFIX-db-sg"
TABLE_BUCKET="$(cfg_get table_bucket_name "$PREFIX-tables")"
INTEGRATION="$PREFIX-s3tables"
WORKGROUP="$PREFIX-wg"
TARGET_PREFIX="$(cfg_get target_prefix demo)"
ENGINE_VERSION="$(cfg_get engine_version 18.4)"
PG_FAMILY="aurora-postgresql$(printf '%s' "$ENGINE_VERSION" | cut -d. -f1)"
DB_NAME="$(cfg_get database testdb)"
DB_USER=pgadmin
MIN_ACU="$(cfg_get min_acu 0.5)"
MAX_ACU="$(cfg_get max_acu 2)"
NAMESPACE="${TARGET_PREFIX}_${DB_NAME}"            # <target prefix>_<source database>
TABLE="public_demo_customers"                      # <source schema>_<source table>
TAG_KEY=demo; TAG_VALUE=reinvent-2026-recap
export AWS_PAGER=""

# Config values end up in sed, JSON, JMESPath and CLI shorthand, so only plain names and numbers pass.
[[ "$PREFIX" =~ ^[a-z][a-z0-9-]{1,20}$ ]] || die "name_prefix '$PREFIX' must match ^[a-z][a-z0-9-]{1,20}\$."
[[ "$TABLE_BUCKET" =~ ^[a-z0-9][a-z0-9-]{1,61}[a-z0-9]$ ]] || die "table_bucket_name '$TABLE_BUCKET' must be 3 to 63 of a-z, 0-9 and -."
[[ "$TARGET_PREFIX" =~ ^[a-z][a-z0-9_]{0,30}$ ]] || die "target_prefix '$TARGET_PREFIX' must match ^[a-z][a-z0-9_]{0,30}\$."
[[ "$DB_NAME" =~ ^[a-z][a-z0-9_]{0,30}$ ]] || die "database '$DB_NAME' must match ^[a-z][a-z0-9_]{0,30}\$."
[[ "$ENGINE_VERSION" =~ ^[0-9]{2}\.[0-9]{1,2}$ ]] || die "engine_version '$ENGINE_VERSION' must look like 18.4."
[[ "$MIN_ACU" =~ ^[0-9]+(\.[0-9])?$ && "$MAX_ACU" =~ ^[0-9]+(\.[0-9])?$ ]] || die "min_acu and max_acu must be numbers such as 0.5 and 2."

use_real_aws() {
  leave_emulator_env
  local profile
  profile="${PROFILE_FLAG:-$(cfg_get profile "")}"
  [[ -n "$profile" ]] && export AWS_PROFILE="$profile"
  export AWS_REGION="${REGION_FLAG:-$(cfg_get region us-east-1)}"
  export AWS_DEFAULT_REGION="$AWS_REGION"
}

# Fills ACCOUNT and the ARNs. Needs use_real_aws first.
load_arns() {
  ACCOUNT="$(aws sts get-caller-identity --query Account --output text)"
  [[ "$ACCOUNT" =~ ^[0-9]{12}$ ]] || die "Could not read the AWS account (aws sts get-caller-identity). Sign in first."
  CLUSTER_ARN="arn:aws:rds:$AWS_REGION:$ACCOUNT:cluster:$CLUSTER"
  WRITER_ARN="arn:aws:rds:$AWS_REGION:$ACCOUNT:db:$WRITER"
  PARAM_GROUP_ARN="arn:aws:rds:$AWS_REGION:$ACCOUNT:cluster-pg:$PARAM_GROUP"
  SUBNET_GROUP_ARN="arn:aws:rds:$AWS_REGION:$ACCOUNT:subgrp:$SUBNET_GROUP"
  WORKGROUP_ARN="arn:aws:athena:$AWS_REGION:$ACCOUNT:workgroup/$WORKGROUP"
  BUCKET_ARN="arn:aws:s3tables:$AWS_REGION:$ACCOUNT:bucket/$TABLE_BUCKET"
  RESULTS_BUCKET="$(cfg_get athena_results_bucket "$PREFIX-athena-results-$ACCOUNT")"
  [[ "$RESULTS_BUCKET" =~ ^[a-z0-9][a-z0-9.-]{1,61}[a-z0-9]$ ]] || die "athena_results_bucket '$RESULTS_BUCKET' is not a valid S3 bucket name."
  # A private, unpredictable scratch folder (query rows, the rendered policy), removed when the script exits.
  SCRATCH="$(mktemp -d "${TMPDIR:-/tmp}/$PREFIX-run.XXXXXX")"; chmod 700 "$SCRATCH"
  trap 'rm -rf -- "$SCRATCH"' EXIT
}

# confirm_target WHAT -> shows the account (last 4 digits, stream-safe), Region and profile, then asks unless YES=1
confirm_target() {
  info "Account ********${ACCOUNT: -4}, Region $AWS_REGION, profile ${AWS_PROFILE:-<default sign-in>}: $1"
  [[ "${YES:-0}" == "1" ]] && return 0
  [[ -t 0 ]] || die "No terminal to ask on. Check the account above, then rerun with --yes."
  local reply
  read -r -p "Continue in this account? [y/N] " reply
  [[ "$reply" == "y" || "$reply" == "Y" ]] || die "Stopped. Nothing was changed."
}

# --- SQL over the RDS Data API (the cluster stays private; no psql, no VPC access from the laptop) ---------
# secret_arn -> the RDS-managed master secret (the value is never read or printed here)
secret_arn() { aws rds describe-db-clusters --db-cluster-identifier "$CLUSTER" --query 'DBClusters[0].MasterUserSecret.SecretArn' --output text; }

# sqlx "SQL" -> runs ONE statement; prints the first cell of the first row ("" when there is none)
sqlx() {
  aws rds-data execute-statement --resource-arn "$CLUSTER_ARN" --secret-arn "$SECRET_ARN" --database "$DB_NAME" \
    --sql "$1" --format-records-as JSON --query formattedRecords --output text > "$SCRATCH/sql.json"
  python3 -c 'import json,sys
t=open(sys.argv[1]).read().strip()
r=json.loads(t) if t and t!="None" else []
print(list(r[0].values())[0] if r else "")' "$SCRATCH/sql.json"
}

# sqlf FILE -> runs every statement in FILE (separated by a line holding only ";;"); prints nothing
sqlf() {
  local stmt
  while IFS= read -r -d $'\x1e' stmt; do
    [[ -n "${stmt//[$' \t\n']/}" ]] || continue
    sqlx "$stmt" >/dev/null
  done < <(awk 'BEGIN{ORS=""} /^;;[[:space:]]*$/ {printf "\x1e"; next} !/^--/ {print $0 "\n"}' "$1"; printf '\x1e')
}

# --- Athena -----------------------------------------------------------------------------------------------
# athena_query "SQL" -> prints the result rows as tab-separated text (header first); dies on failure
athena_query() {
  local id state i=0
  id="$(aws athena start-query-execution --work-group "$WORKGROUP" --query-string "$1" --query QueryExecutionId --output text)"
  while :; do
    state="$(aws athena get-query-execution --query-execution-id "$id" --query 'QueryExecution.Status.State' --output text)"
    case "$state" in
      SUCCEEDED) break ;;
      FAILED|CANCELLED)
        aws athena get-query-execution --query-execution-id "$id" --query 'QueryExecution.Status.StateChangeReason' --output text >&2
        return 1 ;;
    esac
    i=$((i + 1)); [[ $i -gt 90 ]] && { echo "Athena query $id still $state after 3 minutes" >&2; return 1; }
    sleep 2
  done
  aws athena get-query-results --query-execution-id "$id" --output json > "$SCRATCH/athena.json"
  python3 -c 'import json,sys
for row in json.load(open(sys.argv[1]))["ResultSet"]["Rows"]:
    print("\t".join(c.get("VarCharValue","") for c in row["Data"]))' "$SCRATCH/athena.json"
}

# integration_field QUERY -> a field of this demo's integration ("" if it does not exist)
integration_field() {
  aws rds describe-integrations --query "Integrations[?IntegrationName=='$INTEGRATION'] | [0].$1" --output text 2>/dev/null | sed 's/^None$//'
}

# analytics_integration_on -> exit 0 when the account's s3tablescatalog exists in this Region (read-only check)
analytics_integration_on() { aws glue get-catalog --catalog-id s3tablescatalog >/dev/null 2>&1; }

# The one-time, account-wide step the demo never runs for you (see README "Before you run it").
print_enable_steps() {
  cat <<EOF
Integration of S3 table buckets with AWS analytics services is OFF in $AWS_REGION for this account
(aws glue get-catalog --catalog-id s3tablescatalog finds nothing). It is a one-time, account-wide setting.
It applies to ALL table buckets in this Region, now and later, and gives IAM principals with the right IAM
permissions access to them through Athena and other engines. Use a demo account. To turn it on, either:
  * Amazon S3 console > Table buckets > "Integration with AWS analytics services" > Enable integration (preferred), or
  * AWS CLI (the S3 User Guide recipe, "Integrating Amazon S3 Tables with AWS analytics services",
    minus its third-party engine access flag; see the README):
      sed "s/123456789012/\$(aws sts get-caller-identity --query Account --output text)/; s/us-east-1/$AWS_REGION/" \\
        "$HERE/athena/s3tablescatalog.json" > catalog.json
      aws glue create-catalog --region $AWS_REGION --cli-input-json file://catalog.json
It creates the Glue Data Catalog federated catalog "s3tablescatalog" and exposes all table buckets to Athena.
EOF
}

# --- Ownership: setup and teardown touch only what carries the demo tag ------------------------------------
# Every resource this demo creates is tagged demo=reinvent-2026-recap. A resource with the same name but without the
# tag was made by someone else: setup refuses to reuse it and teardown leaves it alone.
# e_* -> exit 0 when the named resource exists (whoever made it); owned_* -> exit 0 when it carries the demo tag.
e_integration() { [[ -n "$(integration_field IntegrationName)" ]]; }
e_cluster()   { aws rds describe-db-clusters --db-cluster-identifier "$CLUSTER" >/dev/null 2>&1; }
e_writer()    { aws rds describe-db-instances --db-instance-identifier "$WRITER" >/dev/null 2>&1; }
e_params()    { aws rds describe-db-cluster-parameter-groups --db-cluster-parameter-group-name "$PARAM_GROUP" >/dev/null 2>&1; }
e_subnets()   { aws rds describe-db-subnet-groups --db-subnet-group-name "$SUBNET_GROUP" >/dev/null 2>&1; }
e_workgroup() { aws athena get-work-group --work-group "$WORKGROUP" >/dev/null 2>&1; }
e_results()   { aws s3api head-bucket --bucket "$RESULTS_BUCKET" --expected-bucket-owner "$ACCOUNT" >/dev/null 2>&1; }
e_bucket()    { aws s3tables get-table-bucket --table-bucket-arn "$BUCKET_ARN" >/dev/null 2>&1; }
e_sg()        { [[ -n "$(sg_id any)" ]]; }

# rds_tagged ARN -> exit 0 when the RDS resource carries the demo tag
rds_tagged() {
  [[ "$(aws rds list-tags-for-resource --resource-name "$1" \
    --query "length(TagList[?Key=='$TAG_KEY' && Value=='$TAG_VALUE'])" --output text 2>/dev/null)" == "1" ]]
}
owned_integration() { [[ "$(integration_field "Tags[?Key=='$TAG_KEY'] | [0].Value")" == "$TAG_VALUE" ]]; }
owned_cluster()   { rds_tagged "$CLUSTER_ARN"; }
owned_writer()    { rds_tagged "$WRITER_ARN"; }
owned_params()    { rds_tagged "$PARAM_GROUP_ARN"; }
owned_subnets()   { rds_tagged "$SUBNET_GROUP_ARN"; }
owned_workgroup() {
  [[ "$(aws athena list-tags-for-resource --resource-arn "$WORKGROUP_ARN" \
    --query "length(Tags[?Key=='$TAG_KEY' && Value=='$TAG_VALUE'])" --output text 2>/dev/null)" == "1" ]]
}
owned_results() {
  [[ "$(aws s3api get-bucket-tagging --bucket "$RESULTS_BUCKET" --expected-bucket-owner "$ACCOUNT" \
    --query "length(TagSet[?Key=='$TAG_KEY' && Value=='$TAG_VALUE'])" --output text 2>/dev/null)" == "1" ]]
}
owned_bucket() {
  [[ "$(aws s3tables list-tags-for-resource --resource-arn "$BUCKET_ARN" --query "tags.\"$TAG_KEY\"" --output text 2>/dev/null)" == "$TAG_VALUE" ]]
}
owned_sg() { [[ -n "$(sg_id owned)" ]]; }

# sg_id any|owned [VPC_ID] -> the id of this demo's security group ("" when none; "owned" needs the demo tag)
sg_id() {
  local filters=("Name=group-name,Values=$SG_NAME")
  [[ "$1" == "owned" ]] && filters+=("Name=tag:$TAG_KEY,Values=$TAG_VALUE")
  [[ -n "${2:-}" ]] && filters+=("Name=vpc-id,Values=$2")
  aws ec2 describe-security-groups --filters "${filters[@]}" --query 'SecurityGroups[0].GroupId' --output text 2>/dev/null | sed 's/^None$//'
}

# ensure_running -> starts the cluster when it is stopped (the demo stops it between sessions to save money)
ensure_running() {
  local st
  st="$(aws rds describe-db-clusters --db-cluster-identifier "$CLUSTER" --query 'DBClusters[0].Status' --output text 2>/dev/null || echo none)"
  [[ "$st" == "stopping" ]] && { info "Cluster is stopping; waiting"; aws rds wait db-cluster-available --db-cluster-identifier "$CLUSTER" 2>/dev/null || sleep 60; st="$(aws rds describe-db-clusters --db-cluster-identifier "$CLUSTER" --query 'DBClusters[0].Status' --output text)"; }
  if [[ "$st" == "stopped" ]]; then
    info "Cluster $CLUSTER is stopped; starting it (a few minutes)"
    aws rds start-db-cluster --db-cluster-identifier "$CLUSTER" >/dev/null
    aws rds wait db-cluster-available --db-cluster-identifier "$CLUSTER"
    aws rds wait db-instance-available --db-instance-identifier "$WRITER"
  fi
}
