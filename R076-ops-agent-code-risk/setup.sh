#!/usr/bin/env bash
# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
# Check the prerequisites, write config.yaml and install the Python dependencies.
#
#   ./setup.sh               everything ./run.sh --real-aws needs (tools, AWS sign-in, gh sign-in, CDK bootstrap)
#   ./setup.sh --local-only  only what ./run.sh --local-synth needs (uv, Node, the CDK CLI)
#
# Creates nothing in AWS or GitHub. Safe to run again.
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

require_cmd uv node npm git
node -e 'process.exit(Number(process.versions.node.split(".")[0])>=20?0:1)' \
  || die "Node.js 20 or later is needed (found $(node --version))."
ensure_cdk
ok "Node $(node --version), CDK CLI $(cdk --version | cut -d' ' -f1), $(uv --version)"
(cd "$HERE" && uv sync --quiet)
ok "Python dependencies installed (aws-cdk-lib, boto3) in $HERE/.venv"
[[ "$LOCAL_ONLY" == "1" ]] && { ok "Ready for ./run.sh --local-synth"; exit 0; }

require_cmd aws gh
aws_env
ID="$(aws sts get-caller-identity --query '[Account,Arn]' --output text 2>/dev/null)" \
  || die "No AWS credentials. Sign in (for example aws sso login --profile YOUR_PROFILE) and export AWS_PROFILE."
ok "AWS sign-in: ${ID##*[[:space:]]} (account ${ID%%[[:space:]]*}) in $REGION"
aws cloudformation describe-stacks --stack-name CDKToolkit --query 'Stacks[0].StackStatus' --output text >/dev/null 2>&1 \
  || die "CDK is not bootstrapped in $REGION. Run: cdk bootstrap aws://ACCOUNT_ID/$REGION"
ok "CDK bootstrap stack found in $REGION"
gh auth status >/dev/null 2>&1 || die "gh is not signed in. Run: gh auth login"
gh_env
ok "GitHub: $FULL_REPO will be created PRIVATE (automatic reviews only run on private repos)"
mkdir -p "$WORK"
ok "Setup complete. Next: ./run.sh --real-aws"
