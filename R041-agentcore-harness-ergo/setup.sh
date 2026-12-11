#!/usr/bin/env bash
# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
# R041 setup: create the harness execution role, then the harness, and wait until it is READY.
#
#   ./setup.sh [--yes]
#
# Creates (all named r041*): one IAM role with one inline policy, one AgentCore harness
# (memory disabled, no tools). Run ./teardown.sh to remove both.
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib.sh
source "$HERE/lib.sh"

YES=0
# shellcheck disable=SC2034  # YES is read by confirm() in lib.sh
while [[ $# -gt 0 ]]; do
  case "$1" in
    --yes) YES=1 ;;
    -h|--help) sed -n '4,9p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) die "Unknown option '$1'. Try --help." ;;
  esac
  shift
done
load_config

ACCOUNT="$(account_id)"
info "Account $(masked "$ACCOUNT")   Region $R041_REGION"
show_identity "$ACCOUNT"
log "  Creates IAM role $R041_ROLE_NAME and harness $R041_HARNESS_NAME"
log "  Default model $R041_DEFAULT_MODEL_ID, turn 2 override: $R041_ERGO_MODEL_ID"
log "  Expected cost of setup + run + teardown: well under US\$0.10 (see README)."
ergo_access_check
role_state "$R041_ROLE_NAME"
[[ "$ROLE_STATE" != "foreign" ]] || refuse_foreign_role "$R041_ROLE_NAME"
confirm "Create these resources in this account?"

base_model() { printf '%s' "${1#*.}"; }   # us.amazon.ergo-1.0 -> amazon.ergo-1.0
P="arn:aws:bedrock:${R041_REGION}:${ACCOUNT}:inference-profile"
DEF_FM="$(base_model "$R041_DEFAULT_MODEL_ID")"; ERGO_FM="$(base_model "$R041_ERGO_MODEL_ID")"
# "*" covers every Region a profile routes to; the Region-less ARN is what the Global profile needs.
FM_ARNS="\"arn:aws:bedrock:*::foundation-model/${DEF_FM}\",\"arn:aws:bedrock:::foundation-model/${DEF_FM}\""
if [[ "$ERGO_FM" != "$DEF_FM" ]]; then
  FM_ARNS+=",\"arn:aws:bedrock:*::foundation-model/${ERGO_FM}\",\"arn:aws:bedrock:::foundation-model/${ERGO_FM}\""
fi
LOGS="arn:aws:logs:${R041_REGION}:${ACCOUNT}:log-group:/aws/bedrock-agentcore/runtimes/*"
WID="arn:aws:bedrock-agentcore:${R041_REGION}:${ACCOUNT}:workload-identity-directory/default"

# Trust: only AgentCore, only on behalf of this account and Region (confused deputy protection).
TRUST="$(cat <<JSON
{"Version":"2012-10-17","Statement":[{"Sid":"AgentCoreAssume","Effect":"Allow",
 "Principal":{"Service":"bedrock-agentcore.amazonaws.com"},"Action":"sts:AssumeRole",
 "Condition":{"StringEquals":{"aws:SourceAccount":"${ACCOUNT}"},
  "ArnLike":{"aws:SourceArn":"arn:aws:bedrock-agentcore:${R041_REGION}:${ACCOUNT}:*"}}}]}
JSON
)"
# Permissions: the harness-security.html sample, trimmed to what this harness uses. Bedrock is
# scoped to the configured inference profiles and their foundation model in every Region. No browser, code interpreter
# or memory statements: the harness has no tools and memory is disabled.
POLICY="$(cat <<JSON
{"Version":"2012-10-17","Statement":[
 {"Sid":"BedrockConfiguredModelsOnly","Effect":"Allow",
  "Action":["bedrock:InvokeModel","bedrock:InvokeModelWithResponseStream"],
  "Resource":["${P}/${R041_DEFAULT_MODEL_ID}","${P}/${R041_ERGO_MODEL_ID}",${FM_ARNS}]},
 {"Sid":"EcrPublicPull","Effect":"Allow","Action":["ecr-public:GetAuthorizationToken","sts:GetServiceBearerToken"],"Resource":"*"},
 {"Sid":"XRay","Effect":"Allow","Action":["xray:PutTraceSegments","xray:PutTelemetryRecords","xray:GetSamplingRules","xray:GetSamplingTargets"],"Resource":"*"},
 {"Sid":"LogsGroup","Effect":"Allow","Action":["logs:CreateLogGroup","logs:DescribeLogStreams"],"Resource":"${LOGS}"},
 {"Sid":"LogsDescribe","Effect":"Allow","Action":"logs:DescribeLogGroups","Resource":"arn:aws:logs:${R041_REGION}:${ACCOUNT}:log-group:*"},
 {"Sid":"LogsStream","Effect":"Allow","Action":["logs:CreateLogStream","logs:PutLogEvents"],"Resource":"${LOGS}:log-stream:*"},
 {"Sid":"Metrics","Effect":"Allow","Action":"cloudwatch:PutMetricData","Resource":"*",
  "Condition":{"StringEquals":{"cloudwatch:namespace":"bedrock-agentcore"}}},
 {"Sid":"WorkloadIdentity","Effect":"Allow",
  "Action":["bedrock-agentcore:GetWorkloadAccessToken","bedrock-agentcore:GetWorkloadAccessTokenForJWT"],
  "Resource":["${WID}","${WID}/workload-identity/harness_${R041_HARNESS_NAME}-*"]}
]}
JSON
)"

info "IAM role $R041_ROLE_NAME"
NEW_ROLE=0
if [[ "$ROLE_STATE" == "ours" ]]; then
  log "  exists and is tagged project=$PROJECT_TAG, updating its trust and permissions"
  aws iam update-assume-role-policy --role-name "$R041_ROLE_NAME" --policy-document "$TRUST"
else
  aws iam create-role --role-name "$R041_ROLE_NAME" --assume-role-policy-document "$TRUST" \
    --description "R041 demo: AgentCore harness execution role" \
    --tags "Key=project,Value=$PROJECT_TAG" >/dev/null
  NEW_ROLE=1
  log "  created"
fi
aws iam put-role-policy --role-name "$R041_ROLE_NAME" --policy-name r041-harness-permissions \
  --policy-document "$POLICY"
aws iam wait role-exists --role-name "$R041_ROLE_NAME"
ROLE_ARN="$(aws iam get-role --role-name "$R041_ROLE_NAME" --query Role.Arn --output text)"
if [[ "$NEW_ROLE" == "1" ]]; then log "  waiting 15s for IAM to propagate"; sleep 15; fi

info "Harness $R041_HARNESS_NAME (polls get-harness until READY, 10 minute timeout)"
for attempt in 1 2 3; do
  if admin create "$ROLE_ARN"; then
    ok "Setup complete. Next: ./run.sh"
    exit 0
  fi
  [[ "$attempt" == "3" ]] && break
  warn "Create attempt $attempt failed (a new role can take a minute to become assumable). Retrying in 20s."
  sleep 20
done
die "Could not create the harness. Run ./teardown.sh to remove the role."
