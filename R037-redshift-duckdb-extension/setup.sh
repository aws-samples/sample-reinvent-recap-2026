#!/usr/bin/env bash
# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
# R037 setup: create the Redshift Serverless namespace + workgroup and seed the demo table.
#
#   ./setup.sh --real-aws    namespace + 4 RPU workgroup in the default VPC, reachable ONLY from this
#                            machine's public IP (/32), seeded through the Data API (about 3-5 minutes)
#   ./setup.sh --emulator    same control-plane and Data API calls against AWS Emulator
#
# Options: --profile NAME, --region NAME, --config FILE, --yes (real AWS: do not ask before creating)
# Remove everything with ./teardown.sh. While the workgroup exists it costs nothing when idle, but the
# endpoint is publicly addressable (locked to your IP), so do not leave it up.
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
MODE=""; YES=0
while [[ $# -gt 0 ]]; do
  case "$1" in
    --emulator) MODE=emulator ;;
    --real-aws) MODE=real ;;
    --yes) YES=1 ;;
    --profile) R037_PROFILE="${2:?}"; shift ;;
    --region) R037_REGION="${2:?}"; shift ;;
    --config) CONFIG_FILE="${2:?}"; shift ;;
    -h|--help) sed -n '4,13p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "Unknown option '$1'. Try --help." >&2; exit 2 ;;
  esac; shift
done
[[ -n "$MODE" ]] || { sed -n '4,13p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; exit 2; }
# shellcheck source=lib.sh
source "$HERE/lib.sh"
load_config
require_cmd aws curl openssl

wait_workgroup() { # wait_workgroup STATUS-TO-WAIT-FOR
  local i s
  for i in $(seq 1 120); do
    s="$(aws_cmd redshift-serverless get-workgroup --workgroup-name "$WG" --query workgroup.status --output text 2>/dev/null || echo GONE)"
    [[ "$s" == "$1" ]] && return 0
    sleep 5
  done
  die "Workgroup $WG did not reach $1 (last status: $s)."
}

mkdir -p "$STATE_DIR"
SG_ID=""

if [[ "$MODE" == "emulator" ]]; then
  emulator_healthy "$EMULATOR_PORT" || EMULATOR_ENDPOINT_PORTS=5 "$HERE/../_shared/emulator/start-emulator.sh" "$EMULATOR_PORT"
  use_emulator
else
  use_real
fi

if [[ -n "$(aws_cmd redshift-serverless list-workgroups --query "workgroups[?workgroupName=='$WG'].workgroupName" --output text)" ]]; then
  # Reuse re-seeds the table (seed.sql runs DELETE), so reuse only a workgroup this demo created.
  if [[ "$MODE" == "real" ]]; then
    has_demo_tag "$(aws_cmd redshift-serverless get-workgroup --workgroup-name "$WG" --query workgroup.workgroupArn --output text)" \
      || die "Workgroup $WG exists but is not tagged demo=$DEMO_TAG, so it is not this demo's and setup will not touch it. Set another name_prefix in config.yaml."
  fi
  [[ "$MODE" == "real" ]] && confirm_real "reuses workgroup $WG (tagged demo=$DEMO_TAG) and re-seeds table r037_sales in it"
  info "Workgroup $WG already exists; reusing it"
else
  NETARGS=()
  if [[ "$MODE" == "real" ]]; then
    MYIP="$(curl -fsS --max-time 10 https://checkip.amazonaws.com | tr -d '[:space:]')" || MYIP=""
    CIDR="${ALLOWED_CIDR:-${MYIP:+$MYIP/32}}"
    cidr_ok "$CIDR" || die "Refusing to open the endpoint to '${CIDR:-nothing}'. Set allowed_cidr in config.yaml to your own IPv4 /32 (or a /24 to /31)."
    [[ "$CIDR" == */32 ]] || warn "allowed_cidr $CIDR covers more than one address. Everyone in it can reach port 5439 (IAM sign-in is still required)."
    VPC="$(aws_cmd ec2 describe-vpcs --filters Name=isDefault,Values=true --query 'Vpcs[0].VpcId' --output text)"
    [[ "$VPC" == vpc-* ]] || die "No default VPC in $REGION. Create one, or edit setup.sh to name your own public subnets."
    SUBNETS="$(aws_cmd ec2 describe-subnets --filters "Name=vpc-id,Values=$VPC" Name=default-for-az,Values=true --query 'Subnets[].SubnetId' --output text)"
    SG_ID="$(aws_cmd ec2 describe-security-groups --filters "Name=group-name,Values=$SG_NAME" "Name=vpc-id,Values=$VPC" "Name=tag:demo,Values=$DEMO_TAG" --query 'SecurityGroups[0].GroupId' --output text)"
    if [[ "$SG_ID" == sg-* ]]; then
      # A group left by an earlier run may hold an old address (now someone else's) or rules added by hand.
      sg_rules_ok "$SG_ID" "$CIDR" || die "Security group $SG_ID ($SG_NAME) has ingress other than TCP 5439 from $CIDR. Run ./teardown.sh, then setup again."
    fi
    confirm_real "creates, tagged demo=$DEMO_TAG:" \
      "security group $SG_NAME in $VPC: TCP 5439 from $CIDR only" \
      "Redshift Serverless namespace $NS (audit logs to CloudWatch, kept $LOG_DAYS days)" \
      "Redshift Serverless workgroup $WG, $BASE_RPU RPU, PUBLICLY ACCESSIBLE (reachable from $CIDR only)" \
      "Remove it all with ./teardown.sh when you are done."
    info "Security group $SG_NAME: port 5439 open to $CIDR only"
    if [[ "$SG_ID" != sg-* ]]; then
      SG_ID="$(aws_cmd ec2 create-security-group --group-name "$SG_NAME" --description "R037 DuckDB demo: Redshift 5439 from one IP" --vpc-id "$VPC" \
        --tag-specifications "ResourceType=security-group,Tags=[{Key=demo,Value=$DEMO_TAG}]" --query GroupId --output text)"
      aws_cmd ec2 authorize-security-group-ingress --group-id "$SG_ID" --protocol tcp --port 5439 --cidr "$CIDR" >/dev/null
    fi
    # shellcheck disable=SC2206
    NETARGS=(--publicly-accessible --security-group-ids "$SG_ID" --subnet-ids $SUBNETS)
  else
    NETARGS=(--publicly-accessible)
  fi

  NS_ARN="$(aws_cmd redshift-serverless list-namespaces --query "namespaces[?namespaceName=='$NS'].namespaceArn | [0]" --output text 2>/dev/null || true)"
  if [[ -n "$NS_ARN" && "$NS_ARN" != None ]]; then
    # Left by a run whose workgroup create failed: reuse it only when this demo tagged it.
    [[ "$MODE" != "real" ]] || has_demo_tag "$NS_ARN" \
      || die "Namespace $NS exists but is not tagged demo=$DEMO_TAG, so it is not this demo's. Set another name_prefix in config.yaml."
    info "Namespace $NS already exists; reusing it"
  else
    LOGARGS=()
    if [[ "$MODE" == "real" ]]; then
      # Redshift would create these log groups itself with no expiry. Creating them first, tagged and with a
      # retention, keeps the audit logs bounded and lets teardown.sh delete exactly these.
      for t in $LOG_TYPES; do
        lg="/aws/redshift/$NS/$t"
        if ! aws_cmd logs create-log-group --log-group-name "$lg" --tags "demo=$DEMO_TAG" 2>/dev/null; then
          [[ "$(aws_cmd logs list-tags-log-group --log-group-name "$lg" --query 'tags.demo' --output text 2>/dev/null)" == "$DEMO_TAG" ]] \
            || die "Log group $lg exists but is not tagged demo=$DEMO_TAG. Set another name_prefix in config.yaml."
        fi
        aws_cmd logs put-retention-policy --log-group-name "$lg" --retention-in-days "$LOG_DAYS"
      done
      # shellcheck disable=SC2206
      LOGARGS=(--log-exports $LOG_TYPES)
    fi
    info "Creating namespace $NS"
    # The admin password is random and never stored: the demo signs in with IAM only.
    ADMIN_PW="Aa1$(openssl rand -hex 12)"
    aws_cmd redshift-serverless create-namespace --namespace-name "$NS" --db-name "$DATABASE" \
      --admin-username awsuser --admin-user-password "$ADMIN_PW" ${LOGARGS[@]+"${LOGARGS[@]}"} --tags "key=demo,value=$DEMO_TAG" >/dev/null
    unset ADMIN_PW
  fi
  info "Creating workgroup $WG (${BASE_RPU} RPU). This takes a few minutes."
  aws_cmd redshift-serverless create-workgroup --workgroup-name "$WG" --namespace-name "$NS" --base-capacity "$BASE_RPU" \
    "${NETARGS[@]}" --tags "key=demo,value=$DEMO_TAG" >/dev/null
fi

wait_workgroup AVAILABLE
ENDPOINT="$(aws_cmd redshift-serverless get-workgroup --workgroup-name "$WG" --query workgroup.endpoint.address --output text)"
seed_warehouse

ok "Workgroup $WG is ready at $ENDPOINT and r037_sales is seeded."
[[ "$MODE" == "real" ]] && warn "The endpoint is public (to $([[ -n "${CIDR:-}" ]] && echo "$CIDR" || echo "the allowed address")). Remove it with ./teardown.sh when you are done."
exit 0
