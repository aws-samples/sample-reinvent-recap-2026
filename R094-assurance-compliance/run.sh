#!/usr/bin/env bash
# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
# R094 AWS Assurance: from sample resources with gaps to ranked findings, then one finding closes.
#
#   ./run.sh [--real-aws] [--yes]   the whole demo: deploy the gaps, assess, fix one gap, assess again,
#                                   print the diff (asks before creating anything; --yes skips it)
#   ./run.sh --prepare [--yes]      only deploy + environment + framework + wait for discovery; run it
#                                   about an hour before you present. Enabling the framework schedules
#                                   a daily assessment (about 3 APUs each) until ./teardown.sh
#
# Runs on real AWS only; the AWS Emulator is not used. Undo everything with ./teardown.sh.
set -euo pipefail
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib.sh"

MODE=full; YES=0
for a in "$@"; do
  case "$a" in
    --real-aws) MODE=full ;;
    --prepare) MODE=prepare ;;
    --yes) YES=1 ;;
    -h|--help) sed -n '4,12p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) die "Unknown option '$a'. Try --help." ;;
  esac
done

require_cmd aws uv node
ensure_cdk
aws_env
ARN="$(aws sts get-caller-identity --query Arn --output text)" || die "No AWS credentials. Run ./setup.sh."
ACCOUNT="$(aws sts get-caller-identity --query Account --output text)"
require_stack_owned_or_absent

info "This uses REAL AWS in account $ACCOUNT, $REGION as ${ARN##*/} and creates:"
log "    CDK stack $STACK: S3 bucket, VPC with no subnets, security group $PREFIX-open-sg, SNS topic $PREFIX-alerts"
log "    AWS Assurance: environment $ENV_NAME (this account, $REGION only), a custom framework with"
log "    3 controls, project $(cfg_get project r094-gaps); first use also creates the service-linked role"
log "    AWSServiceRoleForAssurance and an AWS Config service-linked recorder"
if [[ "$MODE" == "full" ]]; then
  warn "Cost: 2 assessments x 3 controls x 1 batch of <=100 resources = about 6 APUs (USD 0.60 at USD 0.10/APU)."
fi
warn "Enabling the framework schedules a daily assessment (about 3 APUs, USD 0.30 each) until ./teardown.sh."
if [[ "$YES" != "1" ]]; then
  read -r -p "Continue? [y/N] " ans; [[ "$ans" == "y" || "$ans" == "Y" ]] || die "Stopped, nothing created."
fi

info "1. Deploying $STACK with the gaps (fix=false)"
deploy_stack false
ok "Stack deployed. Outputs in $OUTPUTS"

info "2. Environment, custom framework, project; waiting for discovery (up to an hour the first time)"
r094 up --outputs "$OUTPUTS"
[[ "$MODE" == "prepare" ]] && { ok "Prepared. Present with: ./run.sh --yes"; exit 0; }

info "3. First assessment"
r094 assess --label before --outputs "$OUTPUTS"

info "4. Fixing one gap in CDK: the security group loses its SSH rule (fix=true)"
deploy_stack true
ok "Fix deployed. Waiting $SETTLE_MINUTES min so discovery records the change"
for ((m = SETTLE_MINUTES; m > 0; m--)); do log "    still cooking: $m min"; sleep 60; done

info "5. Second assessment"
r094 assess --label after --outputs "$OUTPUTS"

info "6. What changed"
r094 report --outputs "$OUTPUTS"
ok "Done. Remove everything with ./teardown.sh"
