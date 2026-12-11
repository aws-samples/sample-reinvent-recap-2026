#!/usr/bin/env bash
# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
# Create everything the demo needs, then the integration, and wait until it is active. Idempotent.
#   ./setup.sh [--profile NAME] [--region NAME] [--config FILE] [--no-integration] [--yes]
# It shows the account and Region and asks before creating billed resources; --yes skips the question.
# Steps follow the tutorial "Integration with Amazon S3 Tables" in the Aurora User Guide: parameter group, Aurora
# PostgreSQL Serverless v2 cluster (private, RDS Data API for SQL), reboot, table bucket and policy, source table,
# Athena workgroup, the integration with data rules that exclude ssn. The initial sync takes about 8 to 11 minutes.
# It never changes the account-wide "integration with AWS analytics services" setting; it only checks it.
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROFILE_FLAG=""; REGION_FLAG=""; WITH_INTEGRATION=1; YES=0
while [[ $# -gt 0 ]]; do
  case "$1" in
    --profile) PROFILE_FLAG="${2:?}"; shift ;;
    --region) REGION_FLAG="${2:?}"; shift ;;
    --config) CONFIG_FILE="${2:?}"; shift ;;
    --no-integration) WITH_INTEGRATION=0 ;;
    --yes) YES=1 ;;
    -h|--help) sed -n '4,10p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "Unknown option '$1'. Try --help." >&2; exit 2 ;;
  esac; shift
done
# shellcheck source=lib.sh
source "$HERE/lib.sh"
use_real_aws
require_cmd aws python3
load_arns
TAG="Key=$TAG_KEY,Value=$TAG_VALUE"

info "Region $AWS_REGION. Checking the account can use RDS integrations and S3 Tables (read-only)"
aws rds describe-integrations >/dev/null || die "rds:DescribeIntegrations failed."
aws s3tables list-table-buckets >/dev/null || die "s3tables:ListTableBuckets failed."
if analytics_integration_on; then ok "Integration with AWS analytics services is on (s3tablescatalog exists)"
else
  warn "Integration with AWS analytics services is OFF. Setup continues; Athena queries need it:"
  print_enable_steps >&2
fi

# 0. refuse to reuse or modify a resource with one of our names that this demo did not create (no demo tag).
# The table bucket is the strict case: setup would overwrite its resource policy. The results bucket is only written to,
# so a reader may bring their own; teardown leaves it alone either way.
FOREIGN=""
e_cluster && ! owned_cluster && FOREIGN="$FOREIGN cluster:$CLUSTER"
e_writer && ! owned_writer && FOREIGN="$FOREIGN instance:$WRITER"
e_params && ! owned_params && FOREIGN="$FOREIGN parameter-group:$PARAM_GROUP"
e_subnets && ! owned_subnets && FOREIGN="$FOREIGN subnet-group:$SUBNET_GROUP"
e_workgroup && ! owned_workgroup && FOREIGN="$FOREIGN athena-workgroup:$WORKGROUP"
e_integration && ! owned_integration && FOREIGN="$FOREIGN integration:$INTEGRATION"
e_bucket && ! owned_bucket && FOREIGN="$FOREIGN table-bucket:$TABLE_BUCKET"
e_sg && ! owned_sg && FOREIGN="$FOREIGN security-group:$SG_NAME"
[[ -z "$FOREIGN" ]] || die "These exist but do not carry the tag $TAG_KEY=$TAG_VALUE, so this demo did not create them:$FOREIGN. Change name_prefix or table_bucket_name in config.yaml."
if e_results && ! owned_results; then
  warn "S3 bucket $RESULTS_BUCKET exists without the tag $TAG_KEY=$TAG_VALUE. Athena will write results into it; teardown will not delete it."
fi
confirm_target "create or reuse the R067 Aurora cluster (billed while it runs), table bucket and Athena workgroup"

# 1. cluster parameter group (tutorial step 1)
if ! aws rds describe-db-cluster-parameter-groups --db-cluster-parameter-group-name "$PARAM_GROUP" >/dev/null 2>&1; then
  info "Creating the parameter group $PARAM_GROUP ($PG_FAMILY)"
  aws rds create-db-cluster-parameter-group --db-cluster-parameter-group-name "$PARAM_GROUP" \
    --db-parameter-group-family "$PG_FAMILY" --description "R067 Aurora PostgreSQL integration with S3 Tables" --tags "$TAG" >/dev/null
  aws rds modify-db-cluster-parameter-group --db-cluster-parameter-group-name "$PARAM_GROUP" --parameters \
    "ParameterName=rds.logical_replication,ParameterValue=1,ApplyMethod=pending-reboot" \
    "ParameterName=aurora.enhanced_logical_replication,ParameterValue=1,ApplyMethod=pending-reboot" \
    "ParameterName=aurora.logical_replication_backup,ParameterValue=0,ApplyMethod=pending-reboot" \
    "ParameterName=aurora.logical_replication_globaldb,ParameterValue=0,ApplyMethod=pending-reboot" >/dev/null
fi

# 2. the cluster (tutorial step 2): private, Serverless v2, RDS Data API for SQL instead of psql from the laptop
NEW_CLUSTER=0
if aws rds describe-db-clusters --db-cluster-identifier "$CLUSTER" >/dev/null 2>&1; then
  info "Cluster $CLUSTER already exists"
else
  NEW_CLUSTER=1
  VPC="$(aws ec2 describe-vpcs --filters Name=isDefault,Values=true --query 'Vpcs[0].VpcId' --output text)"
  [[ "$VPC" != "None" ]] || die "No default VPC in $AWS_REGION. Create one first."
  SUBNETS="$(aws ec2 describe-subnets --filters "Name=vpc-id,Values=$VPC" --query 'Subnets[].SubnetId' --output text)"
  # A dedicated security group with no ingress rule, instead of the VPC's default group (which lets its members talk to
  # each other and is often changed). SQL goes through the RDS Data API and the integration is AWS-managed, so neither needs a rule.
  SG="$(sg_id owned "$VPC")"
  if [[ -z "$SG" ]]; then
    info "Creating the security group $SG_NAME (no ingress rule)"
    SG="$(aws ec2 create-security-group --group-name "$SG_NAME" --description "R067 demo database, no ingress" --vpc-id "$VPC" \
      --tag-specifications "ResourceType=security-group,Tags=[{Key=$TAG_KEY,Value=$TAG_VALUE}]" --query GroupId --output text)"
  fi
  [[ "$(aws ec2 describe-security-groups --group-ids "$SG" --query 'length(SecurityGroups[0].IpPermissions)' --output text)" == "0" ]] \
    || die "Security group $SG_NAME has an ingress rule. This demo needs none; remove it or change name_prefix."
  info "Creating the subnet group and the cluster $CLUSTER (Aurora PostgreSQL $ENGINE_VERSION, Serverless v2 $MIN_ACU-$MAX_ACU ACU)"
  if ! aws rds describe-db-subnet-groups --db-subnet-group-name "$SUBNET_GROUP" >/dev/null 2>&1; then
    # shellcheck disable=SC2086
    aws rds create-db-subnet-group --db-subnet-group-name "$SUBNET_GROUP" --db-subnet-group-description "R067 demo" \
      --subnet-ids $SUBNETS --tags "$TAG" >/dev/null
  fi
  aws rds create-db-cluster --db-cluster-identifier "$CLUSTER" --engine aurora-postgresql --engine-version "$ENGINE_VERSION" \
    --master-username "$DB_USER" --manage-master-user-password --database-name "$DB_NAME" \
    --db-subnet-group-name "$SUBNET_GROUP" --db-cluster-parameter-group-name "$PARAM_GROUP" \
    --vpc-security-group-ids "$SG" --storage-encrypted \
    --serverless-v2-scaling-configuration "MinCapacity=$MIN_ACU,MaxCapacity=$MAX_ACU" --enable-http-endpoint \
    --tags "$TAG" >/dev/null
  aws rds create-db-instance --db-instance-identifier "$WRITER" --db-cluster-identifier "$CLUSTER" \
    --engine aurora-postgresql --db-instance-class db.serverless --no-publicly-accessible --tags "$TAG" >/dev/null
fi
ensure_running
info "Waiting for the writer instance (about 10 minutes the first time)"
aws rds wait db-instance-available --db-instance-identifier "$WRITER"

# 3. reboot so the parameters take effect, then confirm them (tutorial step 3)
SECRET_ARN="$(secret_arn)"
if [[ "$NEW_CLUSTER" == "1" ]] || [[ "$(sqlx "SHOW rds.logical_replication")" != "on" ]]; then
  info "Rebooting the writer so the logical replication parameters apply"
  aws rds reboot-db-instance --db-instance-identifier "$WRITER" >/dev/null
  sleep 30
  aws rds wait db-instance-available --db-instance-identifier "$WRITER"
fi
RL="$(sqlx "SHOW rds.logical_replication")"; EL="$(sqlx "SHOW aurora.enhanced_logical_replication")"
[[ "$RL" == "on" && "$EL" == "on" ]] || die "rds.logical_replication=$RL, aurora.enhanced_logical_replication=$EL (both must be on)."
ok "SHOW rds.logical_replication = $RL; SHOW aurora.enhanced_logical_replication = $EL"

# 4. table bucket and resource policy (tutorial step 4)
if ! aws s3tables get-table-bucket --table-bucket-arn "$BUCKET_ARN" >/dev/null 2>&1; then
  info "Creating the table bucket $TABLE_BUCKET"
  aws s3tables create-table-bucket --name "$TABLE_BUCKET" --tags "$TAG_KEY=$TAG_VALUE" >/dev/null
fi
sed -e "s/__REGION__/$AWS_REGION/g" -e "s/__ACCOUNT__/$ACCOUNT/g" -e "s/__BUCKET__/$TABLE_BUCKET/g" -e "s/__CLUSTER__/$CLUSTER/g" \
  "$HERE/policy/table-bucket-policy.json.tmpl" > "$SCRATCH/table-bucket-policy.json"
aws s3tables put-table-bucket-policy --table-bucket-arn "$BUCKET_ARN" --resource-policy "file://$SCRATCH/table-bucket-policy.json"
ok "Table bucket $TABLE_BUCKET with the integration policy"

# 5. Athena results bucket and workgroup
if ! e_results; then
  info "Creating the Athena results bucket $RESULTS_BUCKET"
  if [[ "$AWS_REGION" == "us-east-1" ]]; then aws s3api create-bucket --bucket "$RESULTS_BUCKET" >/dev/null
  else aws s3api create-bucket --bucket "$RESULTS_BUCKET" --create-bucket-configuration "LocationConstraint=$AWS_REGION" >/dev/null; fi
  aws s3api put-public-access-block --bucket "$RESULTS_BUCKET" \
    --public-access-block-configuration BlockPublicAcls=true,IgnorePublicAcls=true,BlockPublicPolicy=true,RestrictPublicBuckets=true
  aws s3api put-bucket-tagging --bucket "$RESULTS_BUCKET" --tagging "TagSet=[{Key=$TAG_KEY,Value=$TAG_VALUE}]"
  aws s3api put-bucket-encryption --bucket "$RESULTS_BUCKET" \
    --server-side-encryption-configuration '{"Rules":[{"ApplyServerSideEncryptionByDefault":{"SSEAlgorithm":"AES256"}}]}'
  aws s3api put-bucket-policy --bucket "$RESULTS_BUCKET" --policy "{\"Version\":\"2012-10-17\",\"Statement\":[{\"Sid\":\"DenyInsecureTransport\",\"Effect\":\"Deny\",\"Principal\":\"*\",\"Action\":\"s3:*\",\"Resource\":[\"arn:aws:s3:::$RESULTS_BUCKET\",\"arn:aws:s3:::$RESULTS_BUCKET/*\"],\"Condition\":{\"Bool\":{\"aws:SecureTransport\":\"false\"}}}]}"
  aws s3api put-bucket-lifecycle-configuration --bucket "$RESULTS_BUCKET" \
    --lifecycle-configuration '{"Rules":[{"ID":"expire-query-results","Status":"Enabled","Filter":{},"Expiration":{"Days":7}}]}'
fi
if ! aws athena get-work-group --work-group "$WORKGROUP" >/dev/null 2>&1; then
  # SSE_S3 result encryption and a 1 GiB scan limit per query (the demo scans a few KB)
  aws athena create-work-group --name "$WORKGROUP" --tags "Key=$TAG_KEY,Value=$TAG_VALUE" \
    --configuration "ResultConfiguration={OutputLocation=s3://$RESULTS_BUCKET/results/,EncryptionConfiguration={EncryptionOption=SSE_S3}},EnforceWorkGroupConfiguration=true,BytesScannedCutoffPerQuery=1073741824"
fi

# 6. the source table (tutorial step 6)
if [[ "$(sqlx "select count(*) from pg_tables where schemaname='public' and tablename='demo_customers'")" == "0" ]]; then
  info "Creating public.demo_customers with three rows"
fi
sqlf "$HERE/sql/01-source-table.sql"
ok "public.demo_customers has $(sqlx "select count(*) from public.demo_customers") rows"

[[ "$WITH_INTEGRATION" == "1" ]] || { ok "Setup done without the integration (run ./setup.sh again to create it)"; exit 0; }

# 7. the integration (tutorial step 7); the rules apply in order: prefix and exclude all, include testdb, exclude ssn
if [[ -n "$(integration_field IntegrationName)" ]]; then
  info "Integration $INTEGRATION already exists"
else
  info "Creating the integration $INTEGRATION (data rules exclude the ssn column)"
  # TARGET_PREFIX and DB_NAME are validated in lib.sh. Rule 2 includes every column and rule 3 drops ssn by name, so a
  # sensitive column added later replicates by default; listing the columns in IncludeColumns is the safer pattern.
  RULES="[{\"Database\":\"*\",\"Schema\":\"*\",\"Table\":\"*\",\"Properties\":{\"TargetPrefix\":\"$TARGET_PREFIX\",\"ExcludeColumns\":[\"*\"]}},{\"Database\":\"$DB_NAME\",\"Schema\":\"*\",\"Table\":\"*\",\"Properties\":{\"IncludeColumns\":[\"*\"]}},{\"Database\":\"*\",\"Schema\":\"*\",\"Table\":\"*\",\"Properties\":{\"ExcludeColumns\":[\"ssn\"]}}]"
  python3 -c 'import json,sys; assert len(json.loads(sys.argv[1])) == 3' "$RULES" || die "The data rules are not valid JSON."
  aws rds create-integration --integration-name "$INTEGRATION" --source-arn "$CLUSTER_ARN" --target-arn "$BUCKET_ARN" \
    --data-rules "$RULES" --tags "$TAG" --query '{Name:IntegrationName,Status:Status}' --output table
fi
START="$(date +%s)"
info "Waiting for the integration to become active (the tutorial took about 8 to 11 minutes)"
WAITS=0
while :; do
  ST="$(integration_field Status)"
  case "$ST" in
    active) break ;;
    failed|needs_attention) die "Integration status is $ST: $(integration_field Errors)" ;;
    "") [[ $WAITS -lt 2 ]] || die "Integration $INTEGRATION no longer exists. The cluster is still billed: ./teardown.sh --all, or rerun ./setup.sh." ;;
  esac
  WAITS=$((WAITS + 1))
  [[ $WAITS -le 60 ]] || die "Integration still $ST after 30 minutes. The cluster is still billed: check it, or ./teardown.sh --all."
  sleep 30
done
ok "Integration $INTEGRATION is active after $(( $(date +%s) - START )) s"
