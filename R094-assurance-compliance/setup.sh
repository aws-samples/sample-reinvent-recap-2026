#!/usr/bin/env bash
# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
# Check the prerequisites, write config.yaml, install the Python deps and the pinned CDK CLI.
#
#   ./setup.sh               everything ./run.sh needs (tools, AWS sign-in, CDK bootstrap)
#   ./setup.sh --local-only  only what ./verify.sh --local needs (uv, Node, the CDK CLI)
#
# Creates nothing in AWS. Safe to run again.
set -euo pipefail
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib.sh"

LOCAL_ONLY=0
case "${1:-}" in
  --local-only) LOCAL_ONLY=1 ;;
  -h|--help) sed -n '4,9p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; exit 0 ;;
  "") ;;
  *) die "Unknown option '$1'. Try --help." ;;
esac

if [[ ! -f "$HERE/config.yaml" ]]; then
  cp "$HERE/config.example.yaml" "$HERE/config.yaml"
  ok "Wrote config.yaml from config.example.yaml (edit it to change the Region or names)"
else
  ok "config.yaml exists"
fi

require_cmd uv node npm
node -e 'process.exit(Number(process.versions.node.split(".")[0])>=20?0:1)' \
  || die "Node.js 20 or later is needed (found $(node --version))."
ensure_cdk
(cd "$HERE" && uv sync --quiet)
ok "Node $(node --version), CDK CLI $(cdk --version | cut -d' ' -f1), $(uv --version), Python deps in $HERE/.venv"
[[ "$LOCAL_ONLY" == "1" ]] && { ok "Ready for ./verify.sh --local"; exit 0; }

require_cmd aws
aws_env
ARN="$(aws sts get-caller-identity --query Arn --output text 2>/dev/null)" \
  || die "No AWS credentials. Sign in (for example aws sso login --profile YOUR_PROFILE) and set profile in config.yaml."
ok "AWS sign-in: ${ARN##*/} in account $(aws sts get-caller-identity --query Account --output text), $REGION"
aws cloudformation describe-stacks --stack-name CDKToolkit --query 'Stacks[0].StackStatus' --output text >/dev/null 2>&1 \
  || die "CDK is not bootstrapped in $REGION. Run: (cd cdk && cdk bootstrap aws://ACCOUNT_ID/$REGION)"
ok "CDK bootstrap stack found in $REGION"
ok "Setup complete. Next: ./run.sh --prepare (about an hour before you present), then ./run.sh"
