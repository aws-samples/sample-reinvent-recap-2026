#!/usr/bin/env bash
# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
# Check the prerequisites, write config.yaml and install the Python dependencies.
# Creates nothing in AWS. Safe to run again.
set -euo pipefail
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib.sh"

if [[ ! -f "$HERE/config.yaml" ]]; then
  cp "$HERE/config.example.yaml" "$HERE/config.yaml"
  ok "Wrote config.yaml from config.example.yaml"
  CONFIG_FILE="$HERE/config.yaml"
else
  ok "config.yaml exists"
fi

require_cmd uv aws
(cd "$HERE" && uv sync --quiet)
ok "Python dependencies installed (boto3) in $HERE/.venv"
(cd "$HERE" && uv run --quiet ruff check src tests && uv run --quiet mypy >/dev/null && uv run --quiet pytest -q >/dev/null)
ok "Offline checks pass (ruff, mypy --strict, pytest)"

aws_env
WHO="$(whoami_aws)"   # a plain assignment, so set -e stops here when signed out
ok "AWS sign-in: $WHO in $REGION"
for t in "$NEW_TYPE" "$OLD_TYPE"; do
  n="$(aws ec2 describe-instance-type-offerings --location-type availability-zone \
    --filters Name=instance-type,Values="$t" --query 'length(InstanceTypeOfferings)' --output text)"
  [[ "$n" != "0" ]] || die "$t is not offered in any AZ of $REGION. Try region: us-east-1 in config.yaml."
  ok "$t is offered in $n AZs of $REGION"
done
ok "Setup complete. Next: ./run.sh --dry-run, then ./run.sh"
