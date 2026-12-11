#!/usr/bin/env bash
# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
# Shared settings for the R074 scripts. Source it; do not execute it.
# Expects HERE, and optionally CONFIG_FILE, MODE (real|emulator) set by the caller.
# shellcheck source=lib/common.sh
source "$HERE/lib/common.sh"
if [[ -z "${CONFIG_FILE:-}" && -f "$HERE/config.yaml" ]]; then CONFIG_FILE="$HERE/config.yaml"; fi
export CONFIG_FILE

PREFIX="$(cfg_get name_prefix r074-ai)"
BUDGET_NAME="$PREFIX-daily-bedrock"
TOPIC_NAME="$PREFIX-budget-alerts"
QUEUE_NAME="$PREFIX-budget-alerts-inbox"
AMOUNT="$(cfg_get budget_usd 0.05)"
MODEL_ID="$(cfg_get model_id global.anthropic.claude-haiku-4-5-20251001-v1:0)"
ALERT_EMAIL="$(cfg_get alert_email "")"
EMULATOR_PORT="$(cfg_get emulator_port 9297)"
export AWS_PAGER=""

# These values go into JSON, JMESPath queries and resource names, so only plain shapes are accepted.
_re_prefix='^[a-z0-9-]{1,40}$'; _re_amount='^[0-9]+(\.[0-9]+)?$'; _re_port='^[0-9]{1,5}$'
[[ "$PREFIX" =~ $_re_prefix ]] || die "name_prefix '$PREFIX' must be 1 to 40 characters of a-z, 0-9 and '-'."
[[ "$AMOUNT" =~ $_re_amount ]] || die "budget_usd '$AMOUNT' must be a plain number such as 0.05."
[[ "$EMULATOR_PORT" =~ $_re_port ]] || die "emulator_port '$EMULATOR_PORT' must be a port number."

# load_state -> sets MODE, ACC, TOPIC_ARN and QUEUE_URL from out/state.env (written by deploy.sh).
# The file is read as data with grep/cut, never sourced, so its content cannot run as code.
state_get() { grep -m1 "^$1=" "$HERE/out/state.env" | cut -d= -f2- || true; }
load_state() {
  [[ -f "$HERE/out/state.env" ]] || die "Run ./deploy.sh first."
  MODE="$(state_get MODE)"; ACC="$(state_get ACC)"; TOPIC_ARN="$(state_get TOPIC_ARN)"; QUEUE_URL="$(state_get QUEUE_URL)"
  [[ "$MODE" == real || "$MODE" == emulator ]] || die "out/state.env has an unexpected MODE. Run ./deploy.sh again."
}

use_real_aws() {
  leave_emulator_env
  local profile region
  profile="${PROFILE_FLAG:-$(cfg_get profile "")}"
  region="${REGION_FLAG:-$(cfg_get region us-east-1)}"
  [[ -n "$profile" ]] && export AWS_PROFILE="$profile"
  export AWS_REGION="$region" AWS_DEFAULT_REGION="$region"
}

use_emulator() {
  emulator_healthy "$EMULATOR_PORT" || "$HERE/emulator/start-emulator.sh" "$EMULATOR_PORT"
  # shellcheck source=emulator/emulator-env.sh
  source "$HERE/emulator/emulator-env.sh" "$EMULATOR_PORT"
}

account_id() { aws sts get-caller-identity --query Account --output text; }

# Ownership tag. deploy.sh puts it on everything it creates; deploy.sh and teardown.sh touch an
# existing resource of the same name only when it carries it, so a look-alike name is never changed
# or deleted.
OWNER_TAG_KEY=demo
OWNER_TAG_VALUE=ai-cost-budget-alerts

# owned KIND ID [ACCOUNT]  ->  exit 0 when the resource carries the ownership tag.
#   KIND budget: ID is the budget name (ACCOUNT needed)   topic: ID is the topic ARN   queue: ID is the queue URL
# The Emulator is a throwaway local container started for this demo, so it is not checked there.
owned() {
  local kind="$1" id="$2" acct="${3:-}" v=""
  [[ -n "${EMULATOR_ACTIVE_PORT:-}" ]] && return 0
  case "$kind" in
    budget) v="$(aws budgets list-tags-for-resource --resource-arn "arn:aws:budgets::${acct}:budget/${id}" \
                  --query "ResourceTags[?Key=='${OWNER_TAG_KEY}'].Value | [0]" --output text 2>/dev/null)" || return 1 ;;
    topic)  v="$(aws sns list-tags-for-resource --resource-arn "$id" \
                  --query "Tags[?Key=='${OWNER_TAG_KEY}'].Value | [0]" --output text 2>/dev/null)" || return 1 ;;
    queue)  v="$(aws sqs list-queue-tags --queue-url "$id" --query "Tags.${OWNER_TAG_KEY}" --output text 2>/dev/null)" || return 1 ;;
    *) return 1 ;;
  esac
  [[ "$v" == "$OWNER_TAG_VALUE" ]]
}

# The AI cost budget's request shape, as AWS validates it: a COST budget with an AI cost metric and a
# FilterExpression whose top-level And holds exactly one RECORD_TYPE CONTAINS Usage clause and a
# USAGE_TYPE_GROUP clause naming the AI services (here: Bedrock token-priced inference only).
budget_json() {
  cat <<JSON
{"BudgetName":"$BUDGET_NAME","BudgetType":"COST","TimeUnit":"DAILY",
 "BudgetLimit":{"Amount":"$AMOUNT","Unit":"USD"},
 "Metrics":["PublicOnDemandCost"],
 "FilterExpression":{"And":[
   {"Dimensions":{"Key":"RECORD_TYPE","Values":["Usage"],"MatchOptions":["CONTAINS"]}},
   {"Dimensions":{"Key":"USAGE_TYPE_GROUP","Values":["Bedrock: Inference Model (Token)"],"MatchOptions":["EQUALS"]}}]}}
JSON
}

notifications_json() { # notifications_json TOPIC_ARN
  cat <<JSON
[{"Notification":{"NotificationType":"ACTUAL","ComparisonOperator":"GREATER_THAN","Threshold":50,"ThresholdType":"PERCENTAGE"},
  "Subscribers":[{"SubscriptionType":"SNS","Address":"$1"}]},
 {"Notification":{"NotificationType":"ACTUAL","ComparisonOperator":"GREATER_THAN","Threshold":100,"ThresholdType":"PERCENTAGE"},
  "Subscribers":[{"SubscriptionType":"SNS","Address":"$1"}]}]
JSON
}
