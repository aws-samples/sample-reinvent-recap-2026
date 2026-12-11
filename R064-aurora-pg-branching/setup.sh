#!/usr/bin/env bash
# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
# Create the demo parent: a minimal Aurora PostgreSQL 17 Serverless v2 cluster (0 ACU minimum, so it pauses
# when idle), a small SQL runner Lambda inside its VPC, and a seeded orders table (200,000 rows). Idempotent.
#   ./setup.sh [--profile NAME] [--region NAME] [--config FILE] [--yes]   (--yes skips the account/Region prompt)
# The parent is encrypted at rest and sits behind its own security groups. Branching needs a cluster WITHOUT the
# Data API (verified against the preview), so the runner Lambda does the SQL. Preview note: on 2026-12-07
# CreateBranch rejected an encrypted parent; if it still does, set storage_encrypted: false in config.yaml
# (synthetic data only, see README "Things to know").
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROFILE_FLAG=""; REGION_FLAG=""; YES=0
while [[ $# -gt 0 ]]; do
  case "$1" in
    --yes) YES=1 ;;
    --profile) PROFILE_FLAG="${2:?}"; shift ;;
    --region) REGION_FLAG="${2:?}"; shift ;;
    --config) CONFIG_FILE="${2:?}"; shift ;;
    -h|--help) sed -n '4,10p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "Unknown option '$1'. Try --help." >&2; exit 2 ;;
  esac; shift
done
# shellcheck source=lib.sh
source "$HERE/lib.sh"
use_real_aws
require_cmd aws python3 pip3 curl shasum
TAG="Key=demo,Value=$OWNER_VALUE"
RDS_CA_URL="https://truststore.pki.rds.amazonaws.com/global/global-bundle.pem"

info "Region ${AWS_REGION}. Checking the account can use branching (DescribeBranches)"
aws rds describe-branches >/dev/null || die "DescribeBranches failed: this account or Region may not have the branching preview."
confirm_account "Create (or reuse) an Aurora cluster, a Lambda, an IAM role, a VPC endpoint and three security groups named $PREFIX-*"
ACCOUNT="$(aws sts get-caller-identity --query Account --output text)"

VPC="$(aws ec2 describe-vpcs --filters Name=isDefault,Values=true --query 'Vpcs[0].VpcId' --output text)"
[[ "$VPC" != "None" ]] || die "No default VPC in $AWS_REGION. Create one first."
SUBNETS="$(aws ec2 describe-subnets --filters "Name=vpc-id,Values=$VPC" --query 'Subnets[].SubnetId' --output text)"
for attr in enableDnsSupport:EnableDnsSupport enableDnsHostnames:EnableDnsHostnames; do
  [[ "$(aws ec2 describe-vpc-attribute --vpc-id "$VPC" --attribute "${attr%%:*}" --query "${attr##*:}.Value" --output text)" == "True" ]] \
    || die "VPC $VPC needs ${attr%%:*} turned on so the runner can reach Secrets Manager through its endpoint."
done

# Three dedicated, tagged security groups. The default group is neither used nor changed.
#   DB_SG:   ingress TCP 5432 from SQL_SG only; no egress.
#   SQL_SG:  no ingress; egress TCP 5432 to DB_SG and TCP 443 to VPCE_SG only.
#   VPCE_SG: ingress TCP 443 from SQL_SG only; no egress.
# Branches inherit the parent's groups, so the runner reaches them through DB_SG as well.
TAGSPEC="ResourceType=security-group,Tags=[{Key=demo,Value=$OWNER_VALUE}]"
ensure_sg() { # ensure_sg NAME DESCRIPTION -> prints the group id (created, tagged, default egress revoked)
  local id
  id="$(aws ec2 describe-security-groups --filters "Name=group-name,Values=$1" "Name=vpc-id,Values=$VPC" \
    "Name=tag:demo,Values=$OWNER_VALUE" --query 'SecurityGroups[0].GroupId' --output text)"
  if [[ "$id" == "None" ]]; then
    id="$(aws ec2 create-security-group --group-name "$1" --description "$2" --vpc-id "$VPC" \
      --tag-specifications "$TAGSPEC" --query GroupId --output text)"
  fi
  # On create and on reuse: a run that died right after create leaves the default allow-all egress behind.
  [[ "$(aws ec2 describe-security-groups --group-ids "$id" \
    --query "length(SecurityGroups[0].IpPermissionsEgress[?IpProtocol=='-1' && IpRanges[?CidrIp=='0.0.0.0/0']])" --output text)" == "0" ]] \
    || aws ec2 revoke-security-group-egress --group-id "$id" --ip-permissions 'IpProtocol=-1,IpRanges=[{CidrIp=0.0.0.0/0}]' >/dev/null
  [[ "$(aws ec2 describe-security-groups --group-ids "$id" \
    --query "length(SecurityGroups[0].IpPermissionsEgress[?IpProtocol=='-1' && Ipv6Ranges[?CidrIpv6=='::/0']])" --output text)" == "0" ]] \
    || aws ec2 revoke-security-group-egress --group-id "$id" --ip-permissions 'IpProtocol=-1,Ipv6Ranges=[{CidrIpv6=::/0}]' >/dev/null
  printf '%s' "$id"
}
DB_SG="$(ensure_sg "$DB_SG_NAME" "R064 demo database")"
SQL_SG="$(ensure_sg "$SQL_SG_NAME" "R064 demo SQL runner")"
VPCE_SG="$(ensure_sg "$VPCE_SG_NAME" "R064 demo Secrets Manager endpoint")"
for g in "$DB_SG" "$VPCE_SG"; do
  [[ "$(aws ec2 describe-security-groups --group-ids "$g" \
    --query "length(SecurityGroups[0].IpPermissions[?length(IpRanges)>\`0\` || length(Ipv6Ranges)>\`0\`])" --output text)" == "0" ]] \
    || die "Security group $g has a CIDR ingress rule; refusing to use it."
done
[[ "$(aws ec2 describe-security-groups --group-ids "$SQL_SG" --query 'length(SecurityGroups[0].IpPermissions)' --output text)" == "0" ]] \
  || die "Security group $SQL_SG has an ingress rule; refusing to use it."
# An already-present rule is not an error; anything else is.
allow() { # allow ingress|egress GROUP PORT PEER_GROUP
  local out
  out="$(aws ec2 "authorize-security-group-$1" --group-id "$2" \
    --ip-permissions "IpProtocol=tcp,FromPort=$3,ToPort=$3,UserIdGroupPairs=[{GroupId=$4}]" 2>&1)" \
    || case "$out" in *InvalidPermission.Duplicate*) ;; *) die "$out" ;; esac
}
allow ingress "$DB_SG" 5432 "$SQL_SG"
allow egress "$SQL_SG" 5432 "$DB_SG"
allow ingress "$VPCE_SG" 443 "$SQL_SG"
allow egress "$SQL_SG" 443 "$VPCE_SG"

if [[ "$STORAGE_ENCRYPTED" == "true" ]]; then ENC_FLAG="--storage-encrypted"
else ENC_FLAG="--no-storage-encrypted"; warn "storage_encrypted is false: the parent and its snapshots are NOT encrypted at rest. Synthetic data only; never share its snapshots."; fi

if aws rds describe-db-clusters --db-cluster-identifier "$CLUSTER" >/dev/null 2>&1; then
  info "Cluster $CLUSTER already exists"
  have_sg="$(aws rds describe-db-clusters --db-cluster-identifier "$CLUSTER" --query 'DBClusters[0].VpcSecurityGroups[].VpcSecurityGroupId' --output text)"
  have_enc="$(aws rds describe-db-clusters --db-cluster-identifier "$CLUSTER" --query 'DBClusters[0].StorageEncrypted' --output text | tr '[:upper:]' '[:lower:]')"
  [[ "$have_sg" == "$DB_SG" && "$have_enc" == "$STORAGE_ENCRYPTED" ]] \
    || die "Cluster $CLUSTER was made by an earlier version of setup.sh (security group '$have_sg', encrypted '$have_enc'). Run ./teardown.sh, then ./setup.sh."
else
  info "Creating the subnet group and the cluster $CLUSTER (engine $ENGINE_VERSION, Serverless v2 0-$PARENT_MAX_ACU ACU)"
  # shellcheck disable=SC2086
  aws rds create-db-subnet-group --db-subnet-group-name "$SUBNET_GROUP" --db-subnet-group-description "R064 demo" \
    --subnet-ids $SUBNETS --tags "$TAG" >/dev/null
  aws rds create-db-cluster --db-cluster-identifier "$CLUSTER" --engine aurora-postgresql --engine-version "$ENGINE_VERSION" \
    --master-username demoadmin --manage-master-user-password --database-name "$DB_NAME" \
    --db-subnet-group-name "$SUBNET_GROUP" --vpc-security-group-ids "$DB_SG" "$ENC_FLAG" \
    --serverless-v2-scaling-configuration "MinCapacity=0,MaxCapacity=$PARENT_MAX_ACU,SecondsUntilAutoPause=300" \
    --tags "$TAG" >/dev/null
  aws rds create-db-instance --db-instance-identifier "$WRITER" --db-cluster-identifier "$CLUSTER" \
    --engine aurora-postgresql --db-instance-class db.serverless --no-publicly-accessible --tags "$TAG" >/dev/null
fi

MASTER_ARN="None"
for _ in $(seq 1 24); do
  MASTER_ARN="$(aws rds describe-db-clusters --db-cluster-identifier "$CLUSTER" --query 'DBClusters[0].MasterUserSecret.SecretArn' --output text)"
  [[ "$MASTER_ARN" != "None" ]] && break
  sleep 5
done
[[ "$MASTER_ARN" != "None" ]] || die "The cluster has no managed master secret."

# The runner reads the cluster's managed master secret through a Secrets Manager interface endpoint (the default VPC
# has no NAT). One endpoint in one subnet; about USD 0.01 per hour while it exists. Teardown deletes it.
# Its policy allows only GetSecretValue on that one secret, whoever calls through it (identity policies still apply).
VPCE_POLICY='{"Version":"2012-10-17","Statement":[{"Effect":"Allow","Principal":"*","Action":"secretsmanager:GetSecretValue","Resource":"'"$MASTER_ARN"'"}]}'
VPCE="$(aws ec2 describe-vpc-endpoints --filters "Name=vpc-id,Values=$VPC" "Name=service-name,Values=com.amazonaws.$AWS_REGION.secretsmanager" \
  "Name=tag:demo,Values=$OWNER_VALUE" "Name=tag:Name,Values=$VPCE_NAME" --query 'VpcEndpoints[?State!=`deleted`&&State!=`deleting`]|[0].VpcEndpointId' --output text)"
if [[ "$VPCE" == "None" ]]; then
  info "Creating the Secrets Manager endpoint for the runner"
  VPCE="$(aws ec2 create-vpc-endpoint --vpc-id "$VPC" --vpc-endpoint-type Interface \
    --service-name "com.amazonaws.$AWS_REGION.secretsmanager" --subnet-ids "${SUBNETS%%$'\t'*}" --security-group-ids "$VPCE_SG" \
    --private-dns-enabled --policy-document "$VPCE_POLICY" \
    --tag-specifications "ResourceType=vpc-endpoint,Tags=[{Key=demo,Value=$OWNER_VALUE},{Key=Name,Value=$VPCE_NAME}]" \
    --query VpcEndpoint.VpcEndpointId --output text)"
else
  aws ec2 modify-vpc-endpoint --vpc-endpoint-id "$VPCE" --policy-document "$VPCE_POLICY" >/dev/null
fi
for _ in $(seq 1 60); do
  [[ "$(aws ec2 describe-vpc-endpoints --vpc-endpoint-ids "$VPCE" --query 'VpcEndpoints[0].State' --output text)" == "available" ]] && break
  sleep 5
done
[[ "$(aws ec2 describe-vpc-endpoints --vpc-endpoint-ids "$VPCE" --query 'VpcEndpoints[0].State' --output text)" == "available" ]] \
  || die "Endpoint $VPCE did not become available."

if ! aws iam get-role --role-name "$RUNNER_ROLE" >/dev/null 2>&1; then
  info "Creating the runner role"
  aws iam create-role --role-name "$RUNNER_ROLE" --tags "Key=demo,Value=$OWNER_VALUE" \
    --assume-role-policy-document '{"Version":"2012-10-17","Statement":[{"Effect":"Allow","Principal":{"Service":"lambda.amazonaws.com"},"Action":"sts:AssumeRole"}]}' >/dev/null
  aws iam attach-role-policy --role-name "$RUNNER_ROLE" --policy-arn arn:aws:iam::aws:policy/service-role/AWSLambdaVPCAccessExecutionRole
fi
# The only secret the runner can read is this cluster's master secret.
aws iam put-role-policy --role-name "$RUNNER_ROLE" --policy-name read-master-secret --policy-document \
  '{"Version":"2012-10-17","Statement":[{"Effect":"Allow","Action":"secretsmanager:GetSecretValue","Resource":"'"$MASTER_ARN"'"}]}'

# Create the runner's log group before its first invoke, so it is tagged and expires (Lambda's own group never does).
# An error from pg8000 can carry SQL text into it. Teardown deletes it.
if [[ "$(aws logs describe-log-groups --log-group-name-prefix "$LOG_GROUP" --query "length(logGroups[?logGroupName=='$LOG_GROUP'])" --output text)" == "0" ]]; then
  aws logs create-log-group --log-group-name "$LOG_GROUP" --tags "demo=$OWNER_VALUE"
fi
aws logs put-retention-policy --log-group-name "$LOG_GROUP" --retention-in-days 7

if aws lambda get-function --function-name "$RUNNER" >/dev/null 2>&1; then
  [[ "$(aws lambda get-function-configuration --function-name "$RUNNER" --query 'Environment.Variables.SECRET_ARN' --output text)" != "None" ]] \
    || die "Runner $RUNNER was made by an earlier version of setup.sh. Run ./teardown.sh, then ./setup.sh."
else
  info "Creating the SQL runner Lambda in the cluster's VPC"
  sleep 15   # IAM role propagation
  BUILD="$(mktemp -d)"
  mkdir "$BUILD/pkg"
  pip3 install --quiet --disable-pip-version-check --target "$BUILD/pkg" pg8000==1.31.8 >/dev/null
  cp "$HERE/lambda/handler.py" "$BUILD/pkg/"
  # RDS CA bundle: the runner verifies the database certificate against it (SHA-256 pinned in lib.sh / config.yaml).
  curl --fail --silent --show-error --proto '=https' --tlsv1.2 -o "$BUILD/pkg/global-bundle.pem" "$RDS_CA_URL"
  printf '%s  %s\n' "$RDS_CA_SHA256" "$BUILD/pkg/global-bundle.pem" > "$BUILD/ca.sha256"
  shasum -a 256 -c "$BUILD/ca.sha256" >/dev/null || die "RDS CA bundle checksum mismatch. AWS may have rotated it: check it, then set rds_ca_sha256 in config.yaml."
  (cd "$BUILD/pkg" && python3 -m zipfile -c "$BUILD/runner.zip" . >/dev/null)
  printf 'null' | python3 "$HERE/lambda/payload.py" env "SECRET_ARN=$MASTER_ARN" "DB_NAME=$DB_NAME" > "$SCRATCH/env.json"
  SUBNET_CSV="$(printf '%s' "$SUBNETS" | tr '\t' ',')"
  aws lambda create-function --function-name "$RUNNER" --runtime python3.12 --handler handler.handler \
    --role "arn:aws:iam::$ACCOUNT:role/$RUNNER_ROLE" --zip-file "fileb://$BUILD/runner.zip" --timeout 120 --memory-size 256 \
    --environment "file://$SCRATCH/env.json" \
    --vpc-config "SubnetIds=$SUBNET_CSV,SecurityGroupIds=$SQL_SG" --tags "demo=$OWNER_VALUE" >/dev/null
  rm -rf "$BUILD"
  aws lambda wait function-active-v2 --function-name "$RUNNER"
fi

info "Waiting for the writer instance (about 10 minutes the first time)"
aws rds wait db-instance-available --db-instance-identifier "$WRITER"
register_host parent "$(aws rds describe-db-clusters --db-cluster-identifier "$CLUSTER" --query 'DBClusters[0].Endpoint' --output text)"
if [[ "$(sqlx parent -c "select count(*) from pg_tables where tablename='orders'")" == "0" ]]; then
  info "Seeding 200,000 orders"
  sqlx parent -f "$HERE/seed/seed.sql" >/dev/null
fi
ok "Parent ready: $(sqlx parent -c "select count(*) from orders") orders in $CLUSTER"
