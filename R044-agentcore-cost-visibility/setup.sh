#!/usr/bin/env bash
# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
# R044 setup: execution role, managed harness (waits for READY), then the CDK cost alarm stack.
#
#   ./setup.sh [--yes]
#
# Creates (all named r044*): one IAM role with one inline policy, one AgentCore harness with the
# Code Interpreter tool and memory disabled, and a CDK stack with one SNS topic and one alarm.
# Changes no account-level setting. Run ./teardown.sh to remove everything.
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib.sh
source "$HERE/lib.sh"

YES=0
while [[ $# -gt 0 ]]; do
  case "$1" in
    --yes) YES=1 ;;
    -h|--help) sed -n '4,10p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) die "Unknown option '$1'. Try --help." ;;
  esac
  shift
done
load_config

ACCOUNT="$(account_id)"
info "Account $(masked "$ACCOUNT")   Region $R044_REGION"
transaction_search_check || die "Turn on Transaction Search first (see the NOTE lines), then rerun."
model_check "$R044_DEFAULT_MODEL_ID"
aws cloudformation describe-stacks --stack-name CDKToolkit --query 'Stacks[0].StackStatus' --output text >/dev/null 2>&1 \
  || die "CDK is not bootstrapped in $R044_REGION. Run: cdk bootstrap aws://ACCOUNT_ID/$R044_REGION"
ok "CDK bootstrap stack found"
log "  Creates IAM role $R044_ROLE_NAME, harness $R044_HARNESS_NAME, stack $R044_STACK_NAME"
log "  (SNS topic + alarm $R044_ALARM_NAME at \$$R044_ALARM_THRESHOLD_USD per 5 minutes)."
log "  Expected cost of setup + run + verify + teardown: under US\$0.50 (see README)."
confirm "Create these resources in this account?"

base_model() { printf '%s' "${1#*.}"; }   # global.anthropic.x -> anthropic.x
P="arn:aws:bedrock:${R044_REGION}:${ACCOUNT}:inference-profile"
DEF_FM="$(base_model "$R044_DEFAULT_MODEL_ID")"; ERGO_FM="$(base_model "$R044_ERGO_MODEL_ID")"
LOGS="arn:aws:logs:${R044_REGION}:${ACCOUNT}:log-group:/aws/bedrock-agentcore/runtimes/*"
WID="arn:aws:bedrock-agentcore:${R044_REGION}:${ACCOUNT}:workload-identity-directory/default"

# Trust: only AgentCore, only on behalf of this account and Region (confused deputy protection).
TRUST="$(cat <<JSON
{"Version":"2012-10-17","Statement":[{"Sid":"AgentCoreAssume","Effect":"Allow",
 "Principal":{"Service":"bedrock-agentcore.amazonaws.com"},"Action":"sts:AssumeRole",
 "Condition":{"StringEquals":{"aws:SourceAccount":"${ACCOUNT}"},
  "ArnLike":{"aws:SourceArn":"arn:aws:bedrock-agentcore:${R044_REGION}:${ACCOUNT}:*"}}}]}
JSON
)"
# Permissions: the harness-security.html sample, trimmed to this harness: two models, the
# AWS-managed Code Interpreter, no browser, no memory. The heredoc is safe because demo_config.py
# only accepts model ids matching ^[A-Za-z0-9][A-Za-z0-9.:_-]{0,127}$ (no '*', quote or space).
# Resource "*" on EcrPublicPull and XRay follows the AWS sample: those actions take no resource ARN.
POLICY="$(cat <<JSON
{"Version":"2012-10-17","Statement":[
 {"Sid":"BedrockTwoModelsOnly","Effect":"Allow",
  "Action":["bedrock:InvokeModel","bedrock:InvokeModelWithResponseStream"],
  "Resource":["${P}/${R044_DEFAULT_MODEL_ID}","${P}/${R044_ERGO_MODEL_ID}",
   "arn:aws:bedrock:*::foundation-model/${DEF_FM}","arn:aws:bedrock:::foundation-model/${DEF_FM}",
   "arn:aws:bedrock:*::foundation-model/${ERGO_FM}","arn:aws:bedrock:::foundation-model/${ERGO_FM}"]},
 {"Sid":"CodeInterpreterDefault","Effect":"Allow",
  "Action":["bedrock-agentcore:StartCodeInterpreterSession","bedrock-agentcore:StopCodeInterpreterSession",
   "bedrock-agentcore:GetCodeInterpreterSession","bedrock-agentcore:ListCodeInterpreterSessions",
   "bedrock-agentcore:InvokeCodeInterpreter"],
  "Resource":"arn:aws:bedrock-agentcore:${R044_REGION}:aws:code-interpreter/*"},
 {"Sid":"EcrPublicPull","Effect":"Allow","Action":["ecr-public:GetAuthorizationToken","sts:GetServiceBearerToken"],"Resource":"*"},
 {"Sid":"XRay","Effect":"Allow","Action":["xray:PutTraceSegments","xray:PutTelemetryRecords","xray:GetSamplingRules","xray:GetSamplingTargets"],"Resource":"*"},
 {"Sid":"LogsGroup","Effect":"Allow","Action":["logs:CreateLogGroup","logs:DescribeLogStreams"],"Resource":"${LOGS}"},
 {"Sid":"LogsDescribe","Effect":"Allow","Action":"logs:DescribeLogGroups","Resource":"arn:aws:logs:${R044_REGION}:${ACCOUNT}:log-group:*"},
 {"Sid":"LogsStream","Effect":"Allow","Action":["logs:CreateLogStream","logs:PutLogEvents"],"Resource":"${LOGS}:log-stream:*"},
 {"Sid":"Metrics","Effect":"Allow","Action":"cloudwatch:PutMetricData","Resource":"*",
  "Condition":{"StringEquals":{"cloudwatch:namespace":"bedrock-agentcore"}}},
 {"Sid":"WorkloadIdentity","Effect":"Allow",
  "Action":["bedrock-agentcore:GetWorkloadAccessToken","bedrock-agentcore:GetWorkloadAccessTokenForJWT"],
  "Resource":["${WID}","${WID}/workload-identity/harness_${R044_HARNESS_NAME}-*"]}
]}
JSON
)"

info "IAM role $R044_ROLE_NAME"
NEW_ROLE=0
if aws iam get-role --role-name "$R044_ROLE_NAME" >/dev/null 2>&1; then
  role_owned "$R044_ROLE_NAME" \
    || die "Role $R044_ROLE_NAME exists but is not tagged ${OWNER_TAG_KEY}=${OWNER_TAG_VALUE}. Not changing it. Set role_name in config.yaml to a new name."
  log "  exists and is ours, updating its trust and permissions"
  aws iam update-assume-role-policy --role-name "$R044_ROLE_NAME" --policy-document "$TRUST"
else
  aws iam create-role --role-name "$R044_ROLE_NAME" --assume-role-policy-document "$TRUST" \
    --description "R044 demo: AgentCore harness execution role" \
    --tags "Key=${OWNER_TAG_KEY},Value=${OWNER_TAG_VALUE}" >/dev/null
  NEW_ROLE=1
  log "  created"
fi
aws iam put-role-policy --role-name "$R044_ROLE_NAME" --policy-name r044-harness-permissions \
  --policy-document "$POLICY"
aws iam wait role-exists --role-name "$R044_ROLE_NAME"
ROLE_ARN="$(aws iam get-role --role-name "$R044_ROLE_NAME" --query Role.Arn --output text)"
if [[ "$NEW_ROLE" == "1" ]]; then log "  waiting 15s for IAM to propagate"; sleep 15; fi

info "Harness $R044_HARNESS_NAME (polls get-harness until READY, about 4 minutes)"
CREATED=0
for attempt in 1 2; do
  if admin create "$ROLE_ARN"; then CREATED=1; break; fi
  [[ "$attempt" == "2" ]] && break
  warn "Create attempt $attempt failed (a new role can take a minute to become assumable). Retrying in 20s."
  sleep 20
done
[[ "$CREATED" == "1" ]] || die "Could not create the harness. Run ./teardown.sh to remove the role."

info "CDK stack $R044_STACK_NAME (SNS topic + alarm on $COST_NAMESPACE EstimatedCostTotal)"
if stack_exists "$R044_STACK_NAME" && ! stack_owned "$R044_STACK_NAME"; then
  die "Stack $R044_STACK_NAME exists but is not tagged ${OWNER_TAG_KEY}=${OWNER_TAG_VALUE}. Not changing it. Set stack_name in config.yaml to a new name."
fi
cdk_app deploy "$R044_STACK_NAME" --require-approval never >&2

ok "Setup complete."
log ""
log "ONE CONSOLE STEP (there is no API for it): turn on cost metrics so the alarm gets data."
log "  AgentCore console > Observability > Trends and distribution > Manage >"
log "  Agent metrics > select $R044_HARNESS_NAME > Enable."
log "  Only spans ingested after you enable it are counted. Then: ./run.sh"
