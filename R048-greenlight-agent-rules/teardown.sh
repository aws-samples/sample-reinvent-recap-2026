#!/usr/bin/env bash
# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
#
# Remove what the demo created in AWS (Greenlight's 'Clean up' page plus cdk destroy), then prove
# it is gone. Greenlight's results bucket is shared by every Greenlight project in the account and
# Region, so it is KEPT unless you ask for it by name.
#
#   ./teardown.sh                          asks before deleting this demo's resources
#   ./teardown.sh --yes                    no question about this demo's resources; the results stay
#   ./teardown.sh --delete-results         also delete s3://greenlight-results-<account>-<region>/greenlight/
#   ./teardown.sh --delete-results-bucket  also delete that whole bucket (you type its name to confirm)
#
# Before this, in Kiro: remove my policies from the gateway   (Clean up, step 1)
set -euo pipefail
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib.sh"
YES=0; DEL_RESULTS=0; DEL_BUCKET=0
for a in "$@"; do
  case "$a" in
    --yes) YES=1 ;;
    --delete-results) DEL_RESULTS=1 ;;
    --delete-results-bucket) DEL_RESULTS=1; DEL_BUCKET=1 ;;
    -h|--help) sed -n '5,14p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) die "Unknown option '$a'. Try --help." ;;
  esac
done
require_cmd aws
ensure_cdk; aws_env
ACCOUNT="$(aws sts get-caller-identity --query Account --output text)" || die "No AWS credentials."
export CDK_DEFAULT_ACCOUNT="$ACCOUNT"
BUCKET="greenlight-results-$ACCOUNT-$REGION"
ask() { [[ "$YES" == "1" ]] && return 0; read -r -p "$1 [y/N] " a; [[ "$a" == "y" || "$a" == "Y" ]]; }

ask "Delete stack $STACK, its policies and its dashboard in account $ACCOUNT, $REGION?" || die "Stopped, nothing deleted."

GATEWAY_ID="$(stack_output GatewayId)"; ENGINE_ID="$(stack_output PolicyEngineId)"
if [[ -n "$ENGINE_ID" && "$ENGINE_ID" != "None" ]]; then
  info "Policies still on engine $ENGINE_ID (Greenlight's 'remove my policies' should have removed them)"
  for p in $(aws bedrock-agentcore-control list-policies --policy-engine-id "$ENGINE_ID" --query 'policies[].policyId' --output text); do
    aws bedrock-agentcore-control delete-policy --policy-engine-id "$ENGINE_ID" --policy-id "$p" >/dev/null && echo "deleted policy $p"
  done
  for _ in $(seq 1 30); do
    [[ "$(aws bedrock-agentcore-control list-policies --policy-engine-id "$ENGINE_ID" --query 'length(policies)' --output text)" == "0" ]] && break
    sleep 5
  done
fi

if [[ -n "$GATEWAY_ID" && "$GATEWAY_ID" != "None" ]]; then
  DASH="PolicyBuilder-$GATEWAY_ID"   # by exact name; PolicyBuilder-stack-... dashboards are left alone
  if [[ -n "$(aws cloudwatch list-dashboards --dashboard-name-prefix "$DASH" --query "DashboardEntries[?DashboardName=='$DASH'].DashboardName" --output text)" ]]; then
    aws cloudwatch delete-dashboards --dashboard-names "$DASH" && echo "deleted dashboard $DASH"
  fi
fi

SCOPES="$(aws ec2 describe-network-insights-access-scopes --filters Name=tag-key,Values=PolicyBuilderTarget \
  --query 'length(NetworkInsightsAccessScopes)' --output text 2>/dev/null || echo "?")"
echo "Network Access Scopes tagged PolicyBuilderTarget in $REGION: $SCOPES (this demo has no Runtime, so Greenlight's network check should not have made any; delete yours by hand if it did)"

# The results bucket and its greenlight/ prefix hold every Greenlight project's test results in this
# account and Region, not only this demo's. Delete them only when asked by name, never because of --yes.
if aws s3api head-bucket --bucket "$BUCKET" >/dev/null 2>&1; then
  if [[ "$DEL_RESULTS" == "1" ]]; then
    aws s3 rm "s3://$BUCKET/greenlight/" --recursive --quiet && echo "deleted s3://$BUCKET/greenlight/"
  else
    echo "KEPT  s3://$BUCKET/greenlight/ (shared by all Greenlight projects here; add --delete-results to remove it)"
  fi
  if [[ "$DEL_BUCKET" == "1" ]]; then
    read -r -p "This deletes EVERY version of EVERY object in $BUCKET. Type the bucket name to confirm: " typed
    [[ "$typed" == "$BUCKET" ]] || die "Name did not match; the bucket was not deleted."
    r048 delete-bucket "$BUCKET" "$REGION"
  fi
fi

info "Destroying $STACK"; cdk_run destroy "$STACK" --force >&2

for lg in "/aws/lambda/$PREFIX-issue-refund" "/aws/vendedlogs/bedrock-agentcore/gateway/APPLICATION_LOGS/$GATEWAY_NAME"; do
  if [[ -n "$(aws logs describe-log-groups --log-group-name-prefix "$lg" --query "logGroups[?logGroupName=='$lg'].logGroupName" --output text)" ]]; then
    aws logs delete-log-group --log-group-name "$lg" && echo "deleted log group $lg"
  fi
done
rm -rf "$WORK" "$CDK_OUT" "$CDK_CLI_DIR"

info "Leftover check"
FAIL=0
gone() { if "$@" >/dev/null 2>&1; then printf 'LEFT  %s\n' "$*"; FAIL=1; else printf 'GONE  %s\n' "$*"; fi; }
gone aws cloudformation describe-stacks --stack-name "$STACK"
gone aws iam get-role --role-name "$PREFIX-gateway-role"
gone aws iam get-policy --policy-arn "arn:aws:iam::$ACCOUNT:policy/$PREFIX-gateway-policy"
gone aws lambda get-function --function-name "$PREFIX-issue-refund"
gone aws logs get-delivery-source --name "$PREFIX-gateway-logs-source"
gone aws logs get-delivery-destination --name "$PREFIX-gateway-logs-destination"
[[ -n "$GATEWAY_ID" && "$GATEWAY_ID" != "None" ]] && gone aws bedrock-agentcore-control get-gateway --gateway-identifier "$GATEWAY_ID"
[[ -n "$ENGINE_ID" && "$ENGINE_ID" != "None" ]] && gone aws bedrock-agentcore-control get-policy-engine --policy-engine-id "$ENGINE_ID"
GWS="$(aws bedrock-agentcore-control list-gateways --query "length(items[?name=='$GATEWAY_NAME'])" --output text)"
ENGS="$(aws bedrock-agentcore-control list-policy-engines --query "length(policyEngines[?name=='$ENGINE_NAME'])" --output text)"
LOGS=0
for lg in "/aws/lambda/$PREFIX-issue-refund" "/aws/vendedlogs/bedrock-agentcore/gateway/APPLICATION_LOGS/$GATEWAY_NAME"; do
  LOGS=$((LOGS + $(aws logs describe-log-groups --log-group-name-prefix "$lg" --query "length(logGroups[?logGroupName=='$lg'])" --output text)))
done
DASHES="$(aws cloudwatch list-dashboards --dashboard-name-prefix "PolicyBuilder-$GATEWAY_NAME" --query 'length(DashboardEntries)' --output text)"
echo "gateways named $GATEWAY_NAME: $GWS; policy engines named $ENGINE_NAME: $ENGS; demo log groups: $LOGS; PolicyBuilder-$GATEWAY_NAME* dashboards: $DASHES"
[[ "$GWS" == "0" && "$ENGS" == "0" && "$LOGS" == "0" && "$DASHES" == "0" ]] || FAIL=1
if aws s3api head-bucket --bucket "$BUCKET" >/dev/null 2>&1; then echo "KEPT  s3://$BUCKET (shared Greenlight results bucket; not part of this demo)"; else echo "GONE  s3://$BUCKET"; fi

cat <<'EOF'

To remove Greenlight from this computer as well (Clean up, steps 5 to 7), run these yourself:
  kiro-cli powers uninstall greenlight-for-agents
  c="$(sh ~/aws-greenlight-for-agents/plugins/greenlight-for-agents/skills/agent-policies/scripts/tool uv cache dir)" && [ -n "$c" ] && rm -rf "$c/greenlight-for-agents"
  rm -rf ~/aws-greenlight-for-agents ~/policy-builder-deps ~/.local/bin/dogwood
The project's .greenlight folder (copies of the agent's tool calls) was inside the work dir, now deleted.
EOF
[[ "$FAIL" == "0" ]] && ok "Teardown complete, nothing left." || die "Something is left; see LEFT lines above."
