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
  # lib.sh resolved the settings before config.yaml existed; read them again from the new file.
  # shellcheck source=lib.sh
  source "$HERE/lib.sh"
else
  ok "config.yaml exists"
fi

require_cmd uv aws
(cd "$HERE" && uv sync --quiet)
ok "Python dependencies installed (boto3) in $HERE/.venv"
(cd "$HERE" && uv run --quiet ruff check src tests && uv run --quiet mypy >/dev/null && uv run --quiet pytest -q >/dev/null)
ok "Offline checks pass (ruff, mypy --strict, pytest)"

aws_env
ok "AWS sign-in: $(whoami_aws) in $REGION"
[[ "$(aws ec2 describe-instance-types --instance-types "$INSTANCE_TYPE" \
  --query 'InstanceTypes[0].Hypervisor' --output text)" == "nitro" ]] \
  || die "$INSTANCE_TYPE is not a Nitro instance type; TRIM needs Nitro."
ok "$INSTANCE_TYPE is Nitro"
ok "Setup complete. Next: ./run.sh"
