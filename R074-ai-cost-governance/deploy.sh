#!/usr/bin/env bash
# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
# Create the demo's alert plumbing and the AI cost budget.
#
#   ./deploy.sh [--emulator] [--above-current] [--profile NAME] [--region NAME] [--config FILE] [--yes]
#
#   --above-current   set the budget to today's AI spend so far PLUS budget_usd, so the demo's burst
#                     (not spend from earlier today) is what crosses the thresholds
#
# Creates, all named <name_prefix>-*:
#   * an SNS topic that AWS Budgets may publish to (topic policy scoped to this account)
#   * an SQS queue subscribed to the topic, so the demo can show the alert arriving
#   * (optional) an email subscription to the topic, if alert_email is set in config.yaml
#   * a DAILY AI cost budget for Amazon Bedrock token-priced inference, with alerts at 50% and 100%
# Safe to run again: existing pieces are reused.
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
MODE=real; YES=0; ABOVE=0; PROFILE_FLAG=""; REGION_FLAG=""; CONFIG_FILE=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    --emulator) MODE=emulator ;;
    --yes) YES=1 ;;
    --above-current) ABOVE=1 ;;
    --profile) PROFILE_FLAG="${2:?}"; shift ;;
    --region) REGION_FLAG="${2:?}"; shift ;;
    --config) CONFIG_FILE="${2:?}"; shift ;;
    -h|--help) sed -n '4,18p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "Unknown option '$1'." >&2; exit 2 ;;
  esac; shift
done
# shellcheck source=lib.sh
source "$HERE/lib.sh"
require_cmd aws python3
if [[ "$MODE" == "emulator" ]]; then use_emulator; else use_real_aws; fi

ACC="$(account_id)" || die "No AWS credentials. Sign in (for example 'aws sso login') or pass --profile."
log "  Mode: $MODE   Account: $ACC   Region: $AWS_REGION"
log "  Budget: $BUDGET_NAME, USD $AMOUNT per day, Bedrock token-priced inference, alerts at 50% and 100%"
if [[ "$MODE" == "real" && "$YES" != "1" ]]; then
  log "  This creates an SNS topic, an SQS queue and an AI cost budget in this account (no charge for any of them)."
  [[ "$ABOVE" == "1" ]] && log "  run.sh then sends a Bedrock burst that IS billed (about USD 0.06; load.sh shows the ceiling first)."
  read -r -p "Continue? [y/N] " ans; [[ "$ans" == "y" || "$ans" == "Y" ]] || die "Cancelled. Nothing was created."
fi

# Refuse to touch a resource that has our names but not our ownership tag (checked before anything is created).
existing_topic="$(aws sns list-topics --query "Topics[?ends_with(TopicArn, ':$TOPIC_NAME')].TopicArn | [0]" --output text 2>/dev/null || true)"
if [[ -n "$existing_topic" && "$existing_topic" != "None" ]]; then
  owned topic "$existing_topic" || die "SNS topic $TOPIC_NAME exists but is not tagged ${OWNER_TAG_KEY}=${OWNER_TAG_VALUE}. Not touching it. Pick another name_prefix in config.yaml."
fi
existing_queue="$(aws sqs get-queue-url --queue-name "$QUEUE_NAME" --query QueueUrl --output text 2>/dev/null || true)"
if [[ -n "$existing_queue" ]]; then
  owned queue "$existing_queue" || die "SQS queue $QUEUE_NAME exists but is not tagged ${OWNER_TAG_KEY}=${OWNER_TAG_VALUE}. Not touching it. Pick another name_prefix in config.yaml."
fi
if aws budgets describe-budget --account-id "$ACC" --budget-name "$BUDGET_NAME" >/dev/null 2>&1; then
  owned budget "$BUDGET_NAME" "$ACC" || die "Budget $BUDGET_NAME exists but is not tagged ${OWNER_TAG_KEY}=${OWNER_TAG_VALUE}. Not touching it. Pick another name_prefix in config.yaml."
fi

info "SNS topic for budget alerts"
TOPIC_ARN="$(aws sns create-topic --name "$TOPIC_NAME" --tags "Key=$OWNER_TAG_KEY,Value=$OWNER_TAG_VALUE" --query TopicArn --output text)"
POLICY="$(python3 - "$TOPIC_ARN" "$ACC" <<'PY'
import json, sys
arn, acc = sys.argv[1], sys.argv[2]
print(json.dumps({"Version": "2012-10-17", "Statement": [
  {"Sid": "OwnerManages", "Effect": "Allow", "Principal": {"AWS": f"arn:aws:iam::{acc}:root"},
   "Action": ["SNS:GetTopicAttributes", "SNS:SetTopicAttributes", "SNS:Subscribe", "SNS:Publish", "SNS:DeleteTopic"], "Resource": arn},
  {"Sid": "BudgetsPublish", "Effect": "Allow", "Principal": {"Service": "budgets.amazonaws.com"},
   "Action": "SNS:Publish", "Resource": arn,
   "Condition": {"StringEquals": {"aws:SourceAccount": acc}, "ArnLike": {"aws:SourceArn": f"arn:aws:budgets::{acc}:*"}}},
  {"Sid": "TlsOnly", "Effect": "Deny", "Principal": "*", "Action": "SNS:Publish", "Resource": arn,
   "Condition": {"Bool": {"aws:SecureTransport": "false"}}}]}))
PY
)"
aws sns set-topic-attributes --topic-arn "$TOPIC_ARN" --attribute-name Policy --attribute-value "$POLICY"
log "  $TOPIC_ARN"

info "SQS inbox subscribed to the topic"
QUEUE_URL="$(aws sqs create-queue --queue-name "$QUEUE_NAME" --attributes SqsManagedSseEnabled=true --tags "$OWNER_TAG_KEY=$OWNER_TAG_VALUE" --query QueueUrl --output text)"
QUEUE_ARN="$(aws sqs get-queue-attributes --queue-url "$QUEUE_URL" --attribute-names QueueArn --query Attributes.QueueArn --output text)"
QPOLICY="$(python3 - "$QUEUE_ARN" "$TOPIC_ARN" <<'PY'
import json, sys
q, t = sys.argv[1], sys.argv[2]
print(json.dumps({"Policy": json.dumps({"Version": "2012-10-17", "Statement": [
  {"Effect": "Allow", "Principal": {"Service": "sns.amazonaws.com"}, "Action": "sqs:SendMessage", "Resource": q,
   "Condition": {"ArnEquals": {"aws:SourceArn": t}}},
  {"Sid": "TlsOnly", "Effect": "Deny", "Principal": "*", "Action": "sqs:*", "Resource": q,
   "Condition": {"Bool": {"aws:SecureTransport": "false"}}}]})}))
PY
)"
aws sqs set-queue-attributes --queue-url "$QUEUE_URL" --attributes "$QPOLICY"
aws sns subscribe --topic-arn "$TOPIC_ARN" --protocol sqs --notification-endpoint "$QUEUE_ARN" --attributes RawMessageDelivery=true >/dev/null
log "  $QUEUE_URL"
if [[ -n "$ALERT_EMAIL" ]]; then
  aws sns subscribe --topic-arn "$TOPIC_ARN" --protocol email --notification-endpoint "$ALERT_EMAIL" >/dev/null
  log "  email subscription requested for $ALERT_EMAIL (confirm it from your inbox)"
fi

info "AI cost budget"
if aws budgets describe-budget --account-id "$ACC" --budget-name "$BUDGET_NAME" >/dev/null 2>&1; then
  log "  $BUDGET_NAME already exists; keeping it"
else
  aws budgets create-budget --account-id "$ACC" --budget "$(budget_json)" --notifications-with-subscribers "$(notifications_json "$TOPIC_ARN")" \
    --resource-tags "Key=$OWNER_TAG_KEY,Value=$OWNER_TAG_VALUE"
  log "  created $BUDGET_NAME"
fi
aws budgets describe-budget --account-id "$ACC" --budget-name "$BUDGET_NAME" \
  --query 'Budget.{Name:BudgetName,Limit:BudgetLimit.Amount,Period:TimeUnit,Metric:Metrics[0],Health:HealthStatus.Status}' --output table

if [[ "$ABOVE" == "1" && "$MODE" == "real" ]]; then
  info "Reading today's AI spend so far (the budget reports it within a minute or so of creation)"
  SPEND=""
  for _ in $(seq 18); do
    SPEND="$(aws budgets describe-budget --account-id "$ACC" --budget-name "$BUDGET_NAME" --query 'Budget.CalculatedSpend.ActualSpend.Amount' --output text 2>/dev/null || true)"
    [[ -n "$SPEND" && "$SPEND" != "None" ]] && break
    sleep 5
  done
  [[ "$SPEND" =~ ^[0-9]+(\.[0-9]+)?$ ]] || SPEND=0
  # Values travel as argv, never pasted into the Python source.
  AMOUNT="$(python3 -c 'import sys; print(f"{float(sys.argv[1]) + float(sys.argv[2]):.2f}")' "$SPEND" "$AMOUNT")"
  aws budgets update-budget --account-id "$ACC" --new-budget "$(budget_json)"
  log "  today so far: USD $SPEND, so the budget is now USD $AMOUNT (alerts at 50% and 100% of that)"
fi

mkdir -p "$HERE/out"
printf 'MODE=%s\nACC=%s\nTOPIC_ARN=%s\nQUEUE_URL=%s\n' "$MODE" "$ACC" "$TOPIC_ARN" "$QUEUE_URL" >"$HERE/out/state.env"
ok "Deployed. Budgets can take a few minutes to start tracking new spend."
