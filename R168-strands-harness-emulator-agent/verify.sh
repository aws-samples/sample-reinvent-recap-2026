#!/usr/bin/env bash
# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
# Check, without the agent, that what it reported is really in the Emulator.
#   ./verify.sh [RUN_ID]      (default: the last run, from out/run-id.txt)
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SHARED="$HERE/../_shared"
# shellcheck source=../_shared/lib/common.sh
source "$SHARED/lib/common.sh"
require_cmd aws

RUN_ID="${1:-$(cat "$HERE/out/run-id.txt" 2>/dev/null || true)}"
[[ -n "$RUN_ID" ]] || die "No run id. Pass one, or run ./run.sh first."
CONFIG_FILE="${CONFIG_FILE:-}"; if [[ -z "$CONFIG_FILE" && -f "$HERE/config.yaml" ]]; then CONFIG_FILE="$HERE/config.yaml"; fi
export CONFIG_FILE
PORT="$(cfg_get emulator_port 9297)"
emulator_healthy "$PORT" || die "No Emulator on port $PORT. (Its state is in memory, so after it stops there is nothing to verify.)"
# shellcheck source=../_shared/emulator/emulator-env.sh
source "$SHARED/emulator/emulator-env.sh" "$PORT"
export AWS_PAGER="" AWS_MAX_ATTEMPTS=2

BUCKET="demo-harness-$RUN_ID"; TABLE="demo-harness-orders-$RUN_ID"; QUEUE="demo-harness-events-$RUN_ID"
FAILS=0
pass() { ok "$1"; }
fail() { printf '\033[1;31mFAIL\033[0m %s\n' "$1"; FAILS=$((FAILS + 1)); }

ACCOUNT="$(aws sts get-caller-identity --query Account --output text 2>&1)"
[[ "$ACCOUNT" == "000000000000" ]] && pass "talking to the Emulator (account $ACCOUNT)" || fail "expected the Emulator account, got: $ACCOUNT"

if aws s3api head-bucket --bucket "$BUCKET" >/dev/null 2>&1; then pass "S3 bucket $BUCKET exists"; else fail "S3 bucket $BUCKET not found"; fi
if aws s3api head-object --bucket "$BUCKET" --key report.md >/dev/null 2>&1; then pass "report.md was uploaded to the bucket"; else fail "report.md not in s3://$BUCKET"; fi

STATUS="$(aws dynamodb describe-table --table-name "$TABLE" --query Table.TableStatus --output text 2>/dev/null)"
[[ "$STATUS" == "ACTIVE" ]] && pass "DynamoDB table $TABLE is ACTIVE" || fail "DynamoDB table $TABLE status: ${STATUS:-missing}"
ITEMS="$(aws dynamodb scan --table-name "$TABLE" --select COUNT --query Count --output text 2>/dev/null)"
[[ "$ITEMS" == "5" ]] && pass "table holds 5 orders" || fail "table holds ${ITEMS:-?} items (expected 5)"

URL="$(aws sqs get-queue-url --queue-name "$QUEUE" --query QueueUrl --output text 2>/dev/null)"
if [[ -n "$URL" && "$URL" != "None" ]]; then
  pass "SQS queue $QUEUE exists"
  MSGS="$(aws sqs get-queue-attributes --queue-url "$URL" --attribute-names ApproximateNumberOfMessages --query Attributes.ApproximateNumberOfMessages --output text 2>/dev/null)"
  [[ "$MSGS" == "5" ]] && pass "queue holds 5 messages" || fail "queue holds ${MSGS:-?} messages (expected 5)"
else
  fail "SQS queue $QUEUE not found"
fi

# The copy in the bucket is the one we can check independently: download it and look inside.
if aws s3 cp "s3://$BUCKET/report.md" "$HERE/out/report.md" >/dev/null 2>&1; then
  if grep -q "$TABLE" "$HERE/out/report.md" && grep -q "$QUEUE" "$HERE/out/report.md"; then
    pass "report.md in the bucket names the table and the queue (saved to out/report.md)"
  else
    fail "report.md in the bucket does not mention $TABLE and $QUEUE"
  fi
fi
[[ -s "$HERE/out/work/report.md" ]] || warn "No local copy in out/work/report.md (the agent may have written it elsewhere; see out/tool-calls.log)"

echo
if [[ "$FAILS" == "0" ]]; then ok "Everything the agent reported is really there."; else warn "$FAILS check(s) failed. Agents vary between runs: read the agent's output above, then run it again."; exit 1; fi
