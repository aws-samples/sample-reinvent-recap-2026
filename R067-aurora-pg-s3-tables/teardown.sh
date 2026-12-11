#!/usr/bin/env bash
# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
# Remove what the demo created, in the tutorial's cleanup order. Idempotent.
#   ./teardown.sh              the integration, the tables and namespaces, the table bucket, the Athena workgroup and
#                              results bucket, the writer instance, the cluster (no final snapshot; its managed secret
#                              goes with it), the parameter group and the subnet group, then lists what is left
#   ./teardown.sh --check      read-only: report what exists, delete nothing
#   ./teardown.sh --all --yes  the same as the default, no prompts, plus the local run files
# Options: --profile NAME, --region NAME, --config FILE. Without --yes it shows the account and Region and asks first.
# Exits non-zero ("Teardown incomplete") when anything this demo created is still there.
# Never touched: the account-wide "integration with AWS analytics services" setting (the s3tablescatalog catalog in
# AWS Glue). The demo did not create it, and other table buckets may use it.
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROFILE_FLAG=""; REGION_FLAG=""; CHECK=0; ALL=0; YES=0
while [[ $# -gt 0 ]]; do
  case "$1" in
    --check) CHECK=1 ;;
    --all) ALL=1 ;;
    --yes) YES=1 ;;
    --profile) PROFILE_FLAG="${2:?}"; shift ;;
    --region) REGION_FLAG="${2:?}"; shift ;;
    --config) CONFIG_FILE="${2:?}"; shift ;;
    -h|--help) sed -n '4,13p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "Unknown option '$1'. Try --help." >&2; exit 2 ;;
  esac; shift
done
[[ "$CHECK" == "1" && "$ALL" == "1" ]] && { echo "Use either --check or --all, not both." >&2; exit 2; }
# shellcheck source=lib.sh
source "$HERE/lib.sh"
td_init "$HERE"
use_real_aws
PROFARG=""; [[ -n "${AWS_PROFILE:-}" ]] && PROFARG=" --profile $AWS_PROFILE"
RA="--region $AWS_REGION$PROFARG"

if ! ACCOUNT="$(aws sts get-caller-identity --query Account --output text 2>/dev/null)"; then
  td_left "could not check the AWS resources of R067 in $AWS_REGION (not signed in to AWS)" "Sign in to AWS (for example: aws login), then: $(td_cmd --all --yes)"
  exit 0
fi
load_arns
INCOMPLETE=0
# left DESC STEPS -> td_left, and remember that the teardown is incomplete
left() { INCOMPLETE=1; td_left "$@"; }

# ---------------------------------------------------------------- existence checks
# x_* = exists AND carries the demo tag (lib.sh e_* and owned_*). Teardown deletes only what x_* accepts; a resource with
# one of our names but no tag was made by someone else and is reported as kept (see none_or_kept).
x_integration() { e_integration && owned_integration; }
x_bucket()   { e_bucket && owned_bucket; }
x_cluster()  { e_cluster && owned_cluster; }
x_writer()   { e_writer && owned_writer; }
x_params()   { e_params && owned_params; }
x_subnets()  { e_subnets && owned_subnets; }
x_workgroup(){ e_workgroup && owned_workgroup; }
x_results()  { e_results && owned_results; }
x_sg()       { owned_sg; }
# none_or_kept EXISTS_FN DESC -> not ours and still there: kept, with the reason; otherwise nothing exists
none_or_kept() {
  if "$1"; then td_kept "$2" "exists but does not carry the tag $TAG_KEY=$TAG_VALUE, so this demo did not create it; left alone"
  else td_none "$2"; fi
}
cluster_status() { aws rds describe-db-clusters --db-cluster-identifier "$CLUSTER" --query 'DBClusters[0].Status' --output text 2>/dev/null || echo none; }
# namespaces and tables of the table bucket, one "namespace table" pair per line (the namespace alone when it has no tables)
list_namespaces() { aws s3tables list-namespaces --table-bucket-arn "$BUCKET_ARN" --query 'namespaces[].namespace[0]' --output text 2>/dev/null | tr '\t' '\n' | grep . || true; }
list_tables() { aws s3tables list-tables --table-bucket-arn "$BUCKET_ARN" --namespace "$1" --query 'tables[].name' --output text 2>/dev/null | tr '\t' '\n' | grep . || true; }

# ---------------------------------------------------------------- --check (read-only)
check_all() {
  local st ns n t tables=0 nss=0
  if x_integration; then td_found "RDS integration $INTEGRATION in $AWS_REGION ($(integration_field Status))"; else none_or_kept e_integration "RDS integration $INTEGRATION in $AWS_REGION"; fi
  if x_bucket; then
    for ns in $(list_namespaces); do
      nss=$((nss + 1)); n="$(list_tables "$ns" | wc -l | tr -d ' ')"; tables=$((tables + n))
    done
    td_found "S3 table bucket $TABLE_BUCKET in $AWS_REGION ($nss namespace(s), $tables table(s); the integration creates them)"
  else none_or_kept e_bucket "S3 table bucket $TABLE_BUCKET (and its namespaces and tables) in $AWS_REGION"; fi
  if x_workgroup; then td_found "Athena workgroup $WORKGROUP in $AWS_REGION"; else none_or_kept e_workgroup "Athena workgroup $WORKGROUP in $AWS_REGION"; fi
  if x_results; then td_found "S3 bucket $RESULTS_BUCKET (Athena results)"; else none_or_kept e_results "S3 bucket $RESULTS_BUCKET (Athena results)"; fi
  st="$(cluster_status)"
  if ! x_cluster; then none_or_kept e_cluster "Aurora cluster $CLUSTER in $AWS_REGION"
  else
    case "$st" in stopped|stopping) st="$st; --all starts it first, because a stopped cluster cannot be deleted" ;; esac
    td_found "Aurora cluster $CLUSTER in $AWS_REGION ($st)"
  fi
  if x_writer; then td_found "Aurora writer instance $WRITER in $AWS_REGION"; else none_or_kept e_writer "Aurora writer instance $WRITER in $AWS_REGION"; fi
  if x_params; then td_found "DB cluster parameter group $PARAM_GROUP in $AWS_REGION"; else none_or_kept e_params "DB cluster parameter group $PARAM_GROUP in $AWS_REGION"; fi
  if x_subnets; then td_found "DB subnet group $SUBNET_GROUP in $AWS_REGION"; else none_or_kept e_subnets "DB subnet group $SUBNET_GROUP in $AWS_REGION"; fi
  if x_sg; then td_found "EC2 security group $SG_NAME in $AWS_REGION"; else none_or_kept e_sg "EC2 security group $SG_NAME in $AWS_REGION"; fi
  if analytics_integration_on; then
    td_kept "Glue catalog s3tablescatalog in $AWS_REGION (account-wide analytics integration)" "not created by this demo, free, shared by every table bucket; turn it off in the S3 console only if you no longer want it"
  else td_none "Glue catalog s3tablescatalog in $AWS_REGION (account-wide analytics integration)"; fi
  t="${TMPDIR:-/tmp}/$PREFIX-run"
  if [[ -d "$t" && -n "$(find "$t" -mindepth 1 2>/dev/null | head -n 1)" ]]; then td_found "run files in $t"; fi
  return 0
}

# ---------------------------------------------------------------- teardown, tutorial cleanup order
hand_steps() {
  printf 'aws rds wait db-instance-available %s --db-instance-identifier %s; aws rds delete-db-instance %s --db-instance-identifier %s --skip-final-snapshot; ' "$RA" "$WRITER" "$RA" "$WRITER"
  printf 'aws rds wait db-instance-deleted %s --db-instance-identifier %s; aws rds delete-db-cluster %s --db-cluster-identifier %s --skip-final-snapshot; or rerun: %s' "$RA" "$WRITER" "$RA" "$CLUSTER" "$(td_cmd --all --yes)"
}

teardown_all() {
  local i ns t iarn had_int=0 had_bucket=0 had_wg=0 had_res=0 had_cluster=0 had_writer=0 had_params=0 had_subnets=0 had_sg=0 st started=1
  x_integration && had_int=1; x_bucket && had_bucket=1; x_workgroup && had_wg=1; x_results && had_res=1
  x_cluster && had_cluster=1; x_writer && had_writer=1; x_params && had_params=1; x_subnets && had_subnets=1; x_sg && had_sg=1

  # 1. the integration; wait until describe-integrations no longer lists it
  if [[ "$had_int" == "1" ]]; then
    iarn="$(integration_field IntegrationArn)"
    info "Deleting the integration $INTEGRATION"
    aws rds delete-integration --integration-identifier "$iarn" >/dev/null || warn "could not delete $iarn (it may already be deleting)"
    i=0; while x_integration && [[ $i -lt 90 ]]; do sleep 10; i=$((i + 1)); done
  fi
  # 2. tables, 3. namespaces, 4. the table bucket (a bucket must be empty first)
  if [[ "$had_bucket" == "1" ]] && ! x_integration; then
    for ns in $(list_namespaces); do
      for t in $(list_tables "$ns"); do
        info "Deleting table $ns.$t"
        aws s3tables delete-table --table-bucket-arn "$BUCKET_ARN" --namespace "$ns" --name "$t" || true
      done
      info "Deleting namespace $ns"
      aws s3tables delete-namespace --table-bucket-arn "$BUCKET_ARN" --namespace "$ns" || true
    done
    info "Deleting the table bucket $TABLE_BUCKET"
    aws s3tables delete-table-bucket --table-bucket-arn "$BUCKET_ARN" || true
  fi
  # Athena workgroup and its results bucket
  if [[ "$had_wg" == "1" ]]; then aws athena delete-work-group --work-group "$WORKGROUP" --recursive-delete-option || true; fi
  if [[ "$had_res" == "1" ]]; then
    aws s3 rm "s3://$RESULTS_BUCKET" --recursive >/dev/null || true
    aws s3api delete-bucket --bucket "$RESULTS_BUCKET" --expected-bucket-owner "$ACCOUNT" || true
  fi
  # 5. instance, 6. cluster (Aurora cannot delete a stopped cluster: start it first), 7. parameter group, subnet group
  if [[ "$had_cluster" == "1" ]]; then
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
    if x_writer && [[ "$started" == "1" ]]; then aws rds wait db-instance-available --db-instance-identifier "$WRITER" || true; fi
  fi
  if x_writer && [[ "$started" == "1" ]]; then
    info "Deleting the writer $WRITER"
    aws rds delete-db-instance --db-instance-identifier "$WRITER" --skip-final-snapshot >/dev/null || true
    aws rds wait db-instance-deleted --db-instance-identifier "$WRITER" || true
  fi
  if x_cluster && [[ "$started" == "1" ]]; then
    info "Deleting the cluster $CLUSTER (no final snapshot)"
    aws rds delete-db-cluster --db-cluster-identifier "$CLUSTER" --skip-final-snapshot >/dev/null || true
    aws rds wait db-cluster-deleted --db-cluster-identifier "$CLUSTER" || true
  fi
  if x_params && ! x_cluster; then aws rds delete-db-cluster-parameter-group --db-cluster-parameter-group-name "$PARAM_GROUP" || true; fi
  if x_subnets && ! x_cluster; then aws rds delete-db-subnet-group --db-subnet-group-name "$SUBNET_GROUP" || true; fi
  # the security group last: the database's network interface can take a minute to go
  if x_sg && ! e_cluster; then
    SGID="$(sg_id owned)"
    i=0; while [[ $i -lt 12 ]]; do
      aws ec2 delete-security-group --group-id "$SGID" >/dev/null 2>&1 && break
      i=$((i + 1)); sleep 10
    done
  fi

  # report
  if x_integration; then left "RDS integration $INTEGRATION in $AWS_REGION" "aws rds delete-integration $RA --integration-identifier $(integration_field IntegrationArn)"
  elif [[ "$had_int" == "1" ]]; then td_removed "RDS integration $INTEGRATION in $AWS_REGION"; else none_or_kept e_integration "RDS integration $INTEGRATION in $AWS_REGION"; fi
  if x_bucket; then left "S3 table bucket $TABLE_BUCKET in $AWS_REGION" "Delete every table and namespace, then: aws s3tables delete-table-bucket $RA --table-bucket-arn $BUCKET_ARN (or rerun: $(td_cmd --all --yes))"
  elif [[ "$had_bucket" == "1" ]]; then td_removed "S3 table bucket $TABLE_BUCKET with its namespaces and tables in $AWS_REGION"; else none_or_kept e_bucket "S3 table bucket $TABLE_BUCKET in $AWS_REGION"; fi
  if x_workgroup; then left "Athena workgroup $WORKGROUP in $AWS_REGION" "aws athena delete-work-group $RA --work-group $WORKGROUP --recursive-delete-option"
  elif [[ "$had_wg" == "1" ]]; then td_removed "Athena workgroup $WORKGROUP in $AWS_REGION"; else none_or_kept e_workgroup "Athena workgroup $WORKGROUP in $AWS_REGION"; fi
  if x_results; then left "S3 bucket $RESULTS_BUCKET (Athena results)" "aws s3 rm s3://$RESULTS_BUCKET --recursive$PROFARG; aws s3api delete-bucket$PROFARG --bucket $RESULTS_BUCKET"
  elif [[ "$had_res" == "1" ]]; then td_removed "S3 bucket $RESULTS_BUCKET (Athena results)"; else none_or_kept e_results "S3 bucket $RESULTS_BUCKET (Athena results)"; fi
  if x_writer; then left "Aurora writer instance $WRITER in $AWS_REGION" "$(hand_steps)"
  elif [[ "$had_writer" == "1" ]]; then td_removed "Aurora writer instance $WRITER in $AWS_REGION"; else none_or_kept e_writer "Aurora writer instance $WRITER in $AWS_REGION"; fi
  if x_cluster; then left "Aurora cluster $CLUSTER in $AWS_REGION (status $(cluster_status))" "$(hand_steps)"
  elif [[ "$had_cluster" == "1" ]]; then td_removed "Aurora cluster $CLUSTER in $AWS_REGION (with its managed secret)"; else none_or_kept e_cluster "Aurora cluster $CLUSTER in $AWS_REGION"; fi
  if x_params; then left "DB cluster parameter group $PARAM_GROUP in $AWS_REGION" "aws rds delete-db-cluster-parameter-group $RA --db-cluster-parameter-group-name $PARAM_GROUP"
  elif [[ "$had_params" == "1" ]]; then td_removed "DB cluster parameter group $PARAM_GROUP in $AWS_REGION"; else none_or_kept e_params "DB cluster parameter group $PARAM_GROUP in $AWS_REGION"; fi
  if x_subnets; then left "DB subnet group $SUBNET_GROUP in $AWS_REGION" "aws rds delete-db-subnet-group $RA --db-subnet-group-name $SUBNET_GROUP"
  elif [[ "$had_subnets" == "1" ]]; then td_removed "DB subnet group $SUBNET_GROUP in $AWS_REGION"; else none_or_kept e_subnets "DB subnet group $SUBNET_GROUP in $AWS_REGION"; fi
  if x_sg; then left "EC2 security group $SG_NAME in $AWS_REGION" "aws ec2 delete-security-group $RA --group-id $(sg_id owned)"
  elif [[ "$had_sg" == "1" ]]; then td_removed "EC2 security group $SG_NAME in $AWS_REGION"; else none_or_kept e_sg "EC2 security group $SG_NAME in $AWS_REGION"; fi
  if analytics_integration_on; then
    td_kept "Glue catalog s3tablescatalog in $AWS_REGION (account-wide analytics integration)" "not created by this demo, free, shared by every table bucket"
  fi
  return 0
}

if [[ "$CHECK" == "1" ]]; then check_all; exit 0; fi
confirm_target "delete the R067 resources that carry the tag $TAG_KEY=$TAG_VALUE (the cluster goes without a final snapshot)"
teardown_all
if [[ "$ALL" == "1" ]]; then
  # run files of older versions, which used this fixed path; the scripts now use a mktemp folder removed on exit
  d="${TMPDIR:-/tmp}/$PREFIX-run"
  if [[ -d "$d" ]]; then find "$d" -depth -delete 2>/dev/null || true; td_removed "run files in $d"; fi
fi
[[ "$INCOMPLETE" == "0" ]] || die "Teardown incomplete: see the 'Still there' lines above."
ok "Teardown finished"
