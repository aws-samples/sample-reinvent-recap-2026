#!/usr/bin/env bash
# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
# Re-check the result without changing anything: the saved table (Triad for both types and
# the percent difference) and the state of every instance tagged demo=R061.
# Exit 0 only if the last run saved a Triad rate for both types.
set -euo pipefail
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib.sh"
aws_env
r061 verify
info "aws ec2 describe-instances (tag demo=R061)"
aws ec2 describe-instances --filters Name=tag:demo,Values=R061 \
  --query 'Reservations[].Instances[].[InstanceId,InstanceType,State.Name]' --output text | sed 's/^/    /'
