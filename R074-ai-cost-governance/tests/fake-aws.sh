#!/usr/bin/env bash
# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
# Stand-in for the `aws` command, used only by tests/run-tests.sh (no network, no account).
# FAKE_TAG is the value the demo's ownership tag has on every resource ("None" = untagged).
# Every call is appended to $FAKE_LOG, so a test can see what would have been deleted.
set -u
echo "$1 $2 profile=${AWS_PROFILE:-}" >>"${FAKE_LOG:?}"
case "$1 $2" in
  "sts get-caller-identity") echo 123456789012 ;;
  "budgets describe-budget") echo '{}' ;;
  "sqs get-queue-url") echo "https://sqs.us-east-1.amazonaws.com/123456789012/r074-ai-budget-alerts-inbox" ;;
  "sns list-topics") echo "arn:aws:sns:us-east-1:123456789012:r074-ai-budget-alerts" ;;
  "budgets list-tags-for-resource" | "sqs list-queue-tags" | "sns list-tags-for-resource") echo "${FAKE_TAG:-None}" ;;
  *) : ;;
esac
