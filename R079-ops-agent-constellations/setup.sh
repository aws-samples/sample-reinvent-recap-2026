#!/usr/bin/env bash
# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
# R079 setup: checks prerequisites, deploys one CloudFormation stack (three Agent Spaces, their roles, the
# checkout Lambda, the payments queue and consumer, the alarm), then creates the constellation connections.
#
#   ./setup.sh [--profile NAME] [--region NAME] [--config FILE] [--yes] [--no-connect]
#   ./setup.sh --check     prerequisites only, creates nothing
#
# Creates config.yaml from config.example.yaml when it is missing. Asks before creating anything.
# Nothing here starts an investigation or a chat, so nothing here costs agent time.
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROFILE_FLAG=""; REGION_FLAG=""; CONFIG_FILE=""; YES=0; CHECK=0; CONNECT=1
while [[ $# -gt 0 ]]; do
  case "$1" in
    --yes) YES=1 ;;
    --check) CHECK=1 ;;
    --no-connect) CONNECT=0 ;;
    --profile) PROFILE_FLAG="${2:?}"; shift ;;
    --region) REGION_FLAG="${2:?}"; shift ;;
    --config) CONFIG_FILE="${2:?}"; shift ;;
    -h|--help) sed -n '4,12p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "Unknown option '$1'. Try --help." >&2; exit 2 ;;
  esac; shift
done
if [[ ! -f "$HERE/config.yaml" && -z "$CONFIG_FILE" ]]; then
  cp "$HERE/config.example.yaml" "$HERE/config.yaml"; echo "Wrote config.yaml from config.example.yaml"
fi
# shellcheck source=lib.sh
source "$HERE/lib.sh"
use_real_aws
require_cmd aws python3
mkdir -p "$OUT"

info "Prerequisites"
aws --version 2>&1 | head -n 1
aws devops-agent help >/dev/null 2>&1 || die "This AWS CLI has no 'devops-agent' commands. Update to AWS CLI v2 2.43 or later."
ok "AWS CLI has devops-agent commands"
ACCT="$(account_id 2>/dev/null)" || die "Not signed in to AWS. Sign in (for example: aws login, or aws sso login), then run this again."
ok "signed in to account $ACCT, Region $AWS_REGION"
aws iam get-policy --policy-arn arn:aws:iam::aws:policy/service-role/AIDevOpsConstellationAccessPolicy --query 'Policy.PolicyName' --output text >/dev/null 2>&1 \
  || die "The managed policy AIDevOpsConstellationAccessPolicy was not found in this account."
ok "managed policy AIDevOpsConstellationAccessPolicy exists"
if [[ "$CHECK" == "1" ]]; then
  info "Agent time used this month (investigation hours / on-demand hours)"
  aws devops-agent get-account-usage --query '[monthlyAccountInvestigationHours.usage, monthlyAccountOnDemandHours.usage]' --output text
  echo "Check only: nothing created."; exit 0
fi

# Never update a stack this demo did not create (deploy updates any existing stack of that name in place).
existing="$(aws cloudformation describe-stacks --stack-name "$STACK" --query 'Stacks[0].StackStatus' --output text 2>/dev/null || true)"
if [[ -n "$existing" && "$existing" != "None" && "$(stack_demo_tag)" != "$DEMO_TAG" ]]; then
  die "Stack $STACK already exists in $AWS_REGION without the tag demo=$DEMO_TAG. Set another stack_name in config.yaml."
fi

cat <<EOF

This creates, in account $ACCT ($AWS_REGION), all tagged demo=reinvent-2026-recap:
  stack $STACK: 3 Ops Agent Agent Spaces (lead, checkout team, payments team), 6 IAM roles,
  a checkout Lambda, a payments SQS queue + DLQ + consumer Lambda, and an alarm on checkout errors.
  Then 2 constellation connections (lead -> checkout, lead -> payments), created from both sides.
Idle cost is zero. The Ops Agent bills per agent-second ONLY while an investigation runs
(USD 0.0083 per second, in every space that works). See README.md, Cost.
EOF
if [[ "$YES" != "1" ]]; then
  read -r -p "Continue? [y/N] " a
  [[ "$a" == "y" || "$a" == "Y" ]] || { echo "Cancelled."; exit 1; }
fi

info "Deploying stack $STACK (about 3 minutes)"
aws cloudformation deploy --stack-name "$STACK" --template-file "$HERE/cfn/stack.yaml" \
  --capabilities CAPABILITY_NAMED_IAM --no-fail-on-empty-changeset \
  --parameter-overrides "Prefix=$PREFIX" "LeadSpaceName=$LEAD_NAME" "CheckoutSpaceName=$CHECKOUT_NAME" "PaymentsSpaceName=$PAYMENTS_NAME" \
  --tags demo=reinvent-2026-recap
load_stack
ok "stack deployed: lead $LEAD_ID, checkout $CHECKOUT_ID, payments $PAYMENTS_ID"

if [[ "$CONNECT" == "1" ]]; then "$HERE/scripts/connect_constellation.sh" ${PROFILE_FLAG:+--profile "$PROFILE_FLAG"} ${REGION_FLAG:+--region "$REGION_FLAG"} ${CONFIG_FILE:+--config "$CONFIG_FILE"}; fi
aws devops-agent get-account-usage --output json > "$OUT/usage-baseline.json" 2>/dev/null || true
echo
ok "setup finished"
echo "Next: scripts/show_connections.sh, then scripts/inject_fault.sh (see README.md or demo-script.md)"
