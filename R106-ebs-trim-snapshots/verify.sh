#!/usr/bin/env bash
# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
# Re-check the result without changing anything: TrimState per volume and the block table.
# Exit 0 only if TrimState is enabled on one volume and its snapshot 2 has far fewer blocks.
set -euo pipefail
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib.sh"
aws_env
info "Volumes tagged demo=R106 in $REGION"
aws ec2 describe-volumes --filters Name=tag:demo,Values=R106 \
  --query 'Volumes[].[Tags[?Key==`Name`]|[0].Value,VolumeId,Attachments[0].State]' --output text | sed 's/^/    /'
r106 verify
