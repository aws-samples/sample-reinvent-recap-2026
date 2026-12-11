#!/usr/bin/env bash
# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
# R080 setup: checks prerequisites, deploys one CloudFormation stack (queue, DLQ, consumer Lambda, alarm,
# Agent Space with directed actions on, elevated role scoped to the demo) and prepares the chat helper.
#
#   ./setup.sh [--profile NAME] [--region NAME] [--config FILE] [--yes]
#   ./setup.sh --check     prerequisites only, creates nothing
#
# Creates config.yaml from config.example.yaml when it is missing. Asks before creating anything.
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROFILE_FLAG=""; REGION_FLAG=""; CONFIG_FILE=""; YES=0; CHECK=0
while [[ $# -gt 0 ]]; do
  case "$1" in
    --yes) YES=1 ;;
    --check) CHECK=1 ;;
    --profile) PROFILE_FLAG="${2:?}"; shift ;;
    --region) REGION_FLAG="${2:?}"; shift ;;
    --config) CONFIG_FILE="${2:?}"; shift ;;
    -h|--help) sed -n '4,11p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; exit 0 ;;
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
aws cloudformation list-types --visibility PUBLIC --type RESOURCE --filters TypeNamePrefix=AWS::DevOpsAgent::AgentSpace \
  --query 'TypeSummaries[0].TypeName' --output text 2>/dev/null | grep -q AgentSpace || die "CloudFormation type AWS::DevOpsAgent::AgentSpace is not available in $AWS_REGION."
ok "CloudFormation type AWS::DevOpsAgent::AgentSpace is available"
if [[ "$CHECK" == "1" ]]; then
  info "Agent time used this month (investigation hours / on-demand hours)"
  aws devops-agent get-account-usage --query '[monthlyAccountInvestigationHours.usage, monthlyAccountOnDemandHours.usage]' --output text
  echo "Check only: nothing created."; exit 0
fi

cat <<EOF

This creates, in account $ACCT ($AWS_REGION), all tagged demo=reinvent-2026-recap:
  stack $STACK: SQS queue + DLQ, a Lambda consumer, a CloudWatch alarm, 3 IAM roles,
  an Ops Agent Agent Space (directed actions ON) with an elevated role scoped to this demo only.
Idle cost is zero. The Ops Agent bills per agent-second ONLY while it investigates or chats
(USD 0.0083 per second; new customers get a 2-month free trial). See README.md, Cost.
EOF
if [[ "$YES" != "1" ]]; then
  read -r -p "Continue? [y/N] " a
  [[ "$a" == "y" || "$a" == "Y" ]] || { echo "Cancelled."; exit 1; }
fi

st0="$(aws cloudformation describe-stacks --stack-name "$STACK" --query 'Stacks[0].StackStatus' --output text 2>/dev/null || true)"
if [[ -n "$st0" && "$st0" != "None" && "$(stack_owner)" != "$DEMO_TAG" ]]; then
  die "Stack $STACK already exists in $AWS_REGION and is not tagged demo=$DEMO_TAG, so it is not this demo's. Set another stack_name in config.yaml."
fi
info "Deploying stack $STACK (about 2 minutes)"
aws cloudformation deploy --stack-name "$STACK" --template-file "$HERE/cfn/stack.yaml" \
  --capabilities CAPABILITY_NAMED_IAM --no-fail-on-empty-changeset \
  --parameter-overrides "Prefix=$PREFIX" "AgentSpaceName=$SPACE_NAME" "ElevatedRoleName=$ELEVATED_ROLE" \
  --tags demo=reinvent-2026-recap
load_stack
ok "stack deployed: agent space $AGENT_SPACE_ID"

info "Checking the elevated role registration"
ST="$(aws devops-agent get-association --agent-space-id "$AGENT_SPACE_ID" --association-id "$ASSOCIATION_ID" \
  --query 'association.configuration.aws.agentElevatedRoleArnStatus' --output text 2>/dev/null || true)"
echo "  elevated role status: ${ST:-unknown}"
EA="$(aws devops-agent get-agent-space --agent-space-id "$AGENT_SPACE_ID" --query 'agentSpace.preferences.elevatedActionsEnabled' --output text 2>/dev/null || true)"
echo "  directed actions (elevatedActionsEnabled): ${EA:-unknown}"

info "Chat helper (boto3 in $VENV)"
if [[ ! -x "$PY" ]]; then
  if command -v uv >/dev/null 2>&1; then uv venv --quiet "$VENV" >/dev/null && uv pip install --quiet --python "$PY" boto3
  else python3 -m venv "$VENV" && "$VENV/bin/pip" install --quiet boto3; fi
fi
"$PY" -c "import boto3, botocore; c=boto3.client('devops-agent', region_name='$AWS_REGION'); assert hasattr(c,'send_message'); print('boto3', boto3.__version__, 'has devops-agent send_message')"

cat > "$OUT/state.env" <<EOF
AGENT_SPACE_ID=$AGENT_SPACE_ID
REGION=$AWS_REGION
EOF
aws devops-agent get-account-usage --output json > "$OUT/usage-baseline.json" 2>/dev/null || true
echo
ok "setup finished"
echo "Next: ./scripts/inject_fault.sh   then   ./scripts/run_agent.sh   (see README.md or demo-script.md)"
