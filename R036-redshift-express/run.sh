#!/usr/bin/env bash
# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
# The stopwatch. Run ./setup.sh once first.
#
#   ./run.sh                  express first, then the classic workgroup (if run_baseline: true)
#   ./run.sh --express-only   express only (no workgroup is created)
#   ./run.sh --keep-baseline  do not delete the classic workgroup after its query
#   ./run.sh --yes            do not ask before the classic workgroup is created
set -euo pipefail
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib.sh"
require_cmd aws uv

BASELINE="$RUN_BASELINE"; KEEP=false; YES=0
for arg in "$@"; do
  case "$arg" in
    --express-only) BASELINE=false ;;
    --keep-baseline) KEEP=true ;;
    --yes) YES=1 ;;
    *) sed -n '4,9p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; exit 2 ;;
  esac
done

aws_env; load_state
[[ -n "$BUCKET" && -f "$PARQUET" ]] || die "Run ./setup.sh first."
rm -f "$OUT/express.json" "$OUT/classic.json"
COMMON=(--region "$REGION" --glue-database "$GLUE_DB" --glue-table "$GLUE_TABLE"
        --expected-rows "$EXPECTED_ROWS" --out-dir "$OUT")

info "Path 1: express configuration. No workgroup, no VPC, no subnet, no security group."
log "    workgroups in $REGION right now: $(aws redshift-serverless list-workgroups --query 'length(workgroups)' --output text)"
tq query --path express --setup-seconds 0 --networking "none" "${COMMON[@]}"

if [[ "$BASELINE" == "true" ]]; then
  lookup_network
  assert_stack_ours "$BASELINE_STACK"
  ARN="$(aws sts get-caller-identity --query Arn --output text)"
  confirm "Path 2 creates, in $REGION as ${ARN##*/}:" \
    "    stack $BASELINE_STACK: Redshift Serverless namespace $NAMESPACE and workgroup $WORKGROUP ($BASE_RPU RPU, not public)" \
    "    $( [[ "$KEEP" == true ]] && echo "kept after the query (./teardown.sh removes it)" || echo "deleted again right after its query" )"
  ensure_cdk
  info "Path 2: classic workgroup. cdk deploy $BASELINE_STACK ($BASE_RPU RPU, default VPC, not public). Stopwatch on."
  if [[ "$KEEP" != "true" ]]; then
    # Runs on success and on failure, so a failed query never leaves the workgroup behind.
    trap 'info "Deleting $BASELINE_STACK now (./teardown.sh removes the rest)"; cdk_run destroy "$BASELINE_STACK" --force >&2' EXIT
  fi
  START="$(date +%s)"
  # --require-approval never is safe only while the stacks create no IAM role or security group
  # (tests/test_stacks.py checks this). A copy that adds either should drop the flag.
  cdk_run deploy "$BASELINE_STACK" --exclusively --require-approval never >&2
  SETUP_SECONDS="$(( $(date +%s) - START ))"
  ok "namespace + workgroup ready after ${SETUP_SECONDS} s"
  ADMIN_SECRET="$(aws redshift-serverless get-namespace --namespace-name "$NAMESPACE" \
    --query 'namespace.adminPasswordSecretArn' --output text)"
  tq query --path classic --workgroup "$WORKGROUP" --setup-seconds "$SETUP_SECONDS" \
    --admin-secret-arn "$ADMIN_SECRET" --extra-setup "admin secret + GRANT" \
    --networking "default VPC, $SUBNET_COUNT subnets, default SG" "${COMMON[@]}"
fi

info "Summary ($REGION, measured on this run; the AWS claim for express is a median of about 2 seconds)"
tq summary --out-dir "$OUT"
