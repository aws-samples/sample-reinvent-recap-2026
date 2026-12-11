#!/usr/bin/env bash
# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
# Real-AWS mode. NOT RUN: creating a Private CA on real AWS was out of bounds when this demo was
# built (monthly CA charge, and the IAM for agents integration is in preview). The calls follow the
# documented API and the AWS CLI help (`aws acm-pca create-certificate-authority help`), but this
# script has never executed against AWS. Treat it as UNVERIFIED until you run it once.
#
# COST: a service-affiliated CA is $20 per CA per month, pro-rated: about $0.03 per hour. A
# general-purpose CA is $400 per CA per month, about $0.55 per hour. Certificates add
# $0.001233 per certificate validity-hour (per the pricing page when this was written). The CA is
# billed from creation until deletion; a deleted CA you restore is billed for the time it was deleted.
# Source: https://aws.amazon.com/private-ca/pricing/
#
#   ./real-aws.sh                  one service-affiliated CA (about $0.03 per hour)
#   ./real-aws.sh --with-general   also a general-purpose CA for comparison (about $0.55 per hour)
#   ./real-aws.sh --yes            skip the typed confirmation (for unattended use; you accept the cost)
#   ./real-aws.sh --try-association  also try CreateCertificateAuthorityAssociation with the placeholder
#                                  associated_resource_arn (off by default: IAM manages associations)
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib.sh
source "$HERE/lib.sh"

WITH_GENERAL=0; YES=0; TRY_ASSOC=0
for a in "$@"; do
  case "$a" in
    --with-general) WITH_GENERAL=1 ;;
    --yes) YES=1 ;;
    --try-association) TRY_ASSOC=1 ;;
    -h|--help) sed -n '4,19p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) die "Unknown option '$a'" ;;
  esac
done

require_cmd aws openssl
leave_emulator_env            # never reach real AWS with the Emulator's endpoint or CA bundle by accident
[[ -n "$PROFILE" ]] && export AWS_PROFILE="$PROFILE"
aws sts get-caller-identity --query Account --output text >/dev/null 2>&1 \
  || die "No usable AWS credentials. Sign in first (for example 'aws login' or 'aws sso login')."
ACCOUNT="$(aws sts get-caller-identity --query Account --output text)"
[[ "$REGION" == "us-east-1" ]] \
  || warn "region is $REGION. The CA for AWS IAM for agents is created in us-east-1 (the primary Region); elsewhere the create may fail or the CA may be unusable."

HOURLY="0.03"; [[ "$WITH_GENERAL" == "1" ]] && HOURLY="0.58"
cat >&2 <<EOF

  ########################################################################
  #  THIS CREATES REAL AWS PRIVATE CERTIFICATE AUTHORITIES AND COSTS MONEY
  #
  #  Account: $ACCOUNT   Region: $REGION
  #  Service-affiliated CA : \$20 per month, pro-rated (about \$0.03/hour)
  #  General-purpose CA    : \$400 per month, pro-rated (about \$0.55/hour)
  #  This run              : about \$$HOURLY per hour until the CAs are deleted
  #
  #  The script deletes the CAs when it finishes. If it is interrupted, run ./teardown.sh --real-aws.
  #  A deleted CA stays restorable for $DELETE_DAYS days and is not billed while deleted.
  ########################################################################

EOF
if [[ "$YES" != "1" ]]; then
  [[ -t 0 ]] || die "No terminal to confirm on. Re-run interactively, or pass --yes to accept the cost."
  printf 'Type "create real CAs" to continue: ' >&2
  read -r answer
  [[ "$answer" == "create real CAs" ]] || die "Cancelled. Nothing was created."
fi

step() { printf '\n\033[1;36m--- %s\033[0m\n' "$*"; }
trap 'info "Teardown (finally)"; delete_all_prefixed || warn "Teardown failed: run ./teardown.sh --real-aws"' EXIT

step "1. Create the CA(s)"
GP=""
if [[ "$WITH_GENERAL" == "1" ]]; then GP="$(create_general_purpose "${NAME_PREFIX}-general")"; log "general-purpose:    $GP"; fi
# stdout is the ARN only; stderr goes to a file so a CLI warning never becomes part of the ARN
ERRF="$(mktemp "${TMPDIR:-/tmp}/r093-err.XXXXXX")"
set +e
SA="$(create_service_affiliated "${NAME_PREFIX}-affiliated" 2>"$ERRF")"; rc=$?
set -e
SA_ERR="$(cat "$ERRF")"; rm -f "$ERRF"
if [[ $rc != 0 ]]; then
  log "$SA_ERR"
  die "CreateCertificateAuthority refused the affiliation '$AFFILIATION_CODE'. AWS IAM for agents is in preview: the account may need access first."
fi
log "service-affiliated: $SA"

step "2. Activate the service-affiliated CA (the one IssueCertificate call a caller can still make)"
activate_root_ca "$SA"
[[ -n "$GP" ]] && activate_root_ca "$GP"
if [[ -n "$GP" ]]; then side_by_side "$GP" "$SA"; else
  log "UsageMode:          $(ca_field "$SA" UsageMode)"
  log "ServiceAffiliation: $(ca_field "$SA" ServiceAffiliation.ServiceAffiliationCode)"
fi

step "3. Try to issue an end-entity certificate as the plain caller"
set +e; out="$(issue_end_entity "$SA")"; rc=$?; set -e
if [[ $rc == 0 ]]; then warn "Issued: $out (the docs say this should be refused)"; else log "REFUSED: $(error_line "$out")"; fi

step "4. Associations"
log "The IAM for agents flow creates associations itself when you attach the CA as an X.509 outbound"
log "signer; the docs say you do not call AWS Private CA for that."
if [[ "$TRY_ASSOC" != "1" ]]; then
  log "Skipped: pass --try-association to try the direct call with the placeholder ARN $RESOURCE_ARN."
  exit 0   # the EXIT trap deletes the CA(s)
fi
log "Trying the direct call anyway (--try-association):"
try_cmd pca create-certificate-authority-association --certificate-authority-arn "$SA" --associated-resource-arn "$RESOURCE_ARN"
if [[ "$TRY_RC" == 0 ]]; then
  log "Association created for the placeholder ARN."
  pca list-certificate-authority-associations --certificate-authority-arn "$SA" --output json
  step "5. Try to delete the CA while it is associated"
  pca update-certificate-authority --certificate-authority-arn "$SA" --status DISABLED
  try_cmd pca delete-certificate-authority --certificate-authority-arn "$SA" --permanent-deletion-time-in-days "$DELETE_DAYS"
  if [[ "$TRY_RC" != 0 ]]; then log "REFUSED: $(error_line "$TRY_OUT")"
  else warn "Deletion accepted while associated. The docs say the API blocks it only for some affiliations."; fi
else
  log "Refused: $(error_line "$TRY_OUT")"
  log "Without an association there is nothing to protect, so the delete-while-associated step is skipped."
fi
# The EXIT trap removes associations, disables and deletes whatever is left.
