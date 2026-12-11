#!/usr/bin/env bash
# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
# R106 Amazon EBS TRIM: deleted data stays out of the next snapshot.
#
#   ./run.sh [--real-aws]   the whole demo (default): stage, then finish
#   ./run.sh --stage        instance, two volumes, 2 GiB written to each, snapshot 1 (pre-stage this)
#   ./run.sh --finish       delete the files, fstrim, snapshot 2, block table from the EBS direct APIs
#   add --yes to skip the question before anything is created
set -euo pipefail
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib.sh"

MODE="--real-aws"; YES=""
for a in "$@"; do
  case "$a" in
    --real-aws|--stage|--finish) MODE="$a" ;;
    --yes) YES=1 ;;
    -h|--help) sed -n '4,9p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) die "Unknown option '$a'. Try --help." ;;
  esac
done

aws_env
WHO="$(whoami_aws)"

if [[ "$MODE" != "--finish" && -z "$YES" ]]; then
  info "This creates, in $REGION ($AZ) as $WHO, everything tagged demo=R106:"
  log "    IAM role $PREFIX-ssm-role + instance profile (AmazonSSMManagedInstanceCore only)"
  log "    security group $PREFIX-sg (tcp 443 in and out, within the group only), 3 interface VPC endpoints (ssm, ssmmessages, ec2messages)"
  log "    one $INSTANCE_TYPE instance with no public IP, two ${VOLUME_GIB} GiB gp3 volumes, four snapshots"
  log "    About USD 0.10 for a 45-minute run. ./teardown.sh removes all of it."
  log "    The SSM endpoints use private DNS for the whole default VPC: while they exist, other"
  log "    resources in that VPC that call SSM are refused. The run stops if the VPC is not empty."
  read -r -p "Continue? [y/N] " ans; [[ "$ans" == "y" || "$ans" == "Y" ]] || die "Stopped, nothing created."
fi

# Nothing expires on its own, so say it on every exit, including a failed run.
trap 'warn "Anything created keeps costing (about USD 28 per month) until you run ./teardown.sh."' EXIT

case "$MODE" in
  --stage) r106 stage ;;
  --finish) r106 finish ;;
  --real-aws) r106 stage && r106 finish ;;
esac
