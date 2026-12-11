#!/usr/bin/env bash
# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
# AWS Private CA service-affiliated mode demo.
#   ./run.sh              Emulator mode (default): no AWS account, no cost
#   ./run.sh --emulator   same as above
#   ./run.sh --keep       Emulator mode, leave the Emulator container running afterwards
#   ./run.sh --real-aws   real AWS (costs money, asks for confirmation; see real-aws.sh)
#   ./run.sh -h
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib.sh
source "$HERE/lib.sh"

MODE=emulator
KEEP=0
for a in "$@"; do
  case "$a" in
    --emulator) MODE=emulator ;;
    --keep) KEEP=1 ;;
    --real-aws) MODE=real ;;
    -h|--help)
      sed -n '4,10p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) die "Unknown option '$a'. Try ./run.sh -h" ;;
  esac
done

if [[ "$MODE" == "real" ]]; then exec "$HERE/real-aws.sh"; fi

require_cmd aws curl openssl
SUMMARY=""
note_result() { SUMMARY="${SUMMARY}$(printf '%-9s %s' "$1" "$2")"$'\n'; }
step() { printf '\n\033[1;36m--- %s\033[0m\n' "$*"; }

STARTED=0
emulator_healthy "$EMULATOR_PORT" || STARTED=1
info "Starting (or reusing) the Emulator on port $EMULATOR_PORT"
"$HERE/../_shared/emulator/start-emulator.sh" "$EMULATOR_PORT"
enter_emulator_env "$EMULATOR_PORT"   # stops here unless every call goes to the local Emulator
REGION="${AWS_REGION:-us-east-1}"

cleanup() {
  local rc=$?
  trap - EXIT
  info "Teardown: deleting every CA named ${NAME_PREFIX}-*"
  delete_all_prefixed || warn "Teardown hit an error; run ./teardown.sh"
  left="$(live_cas_with_prefix 2>/dev/null || true)"
  if [[ -n "$left" && "$left" != "None" ]]; then warn "CAs still not deleted: $left"; rc=1; fi
  if [[ "$KEEP" == "0" && "$STARTED" == "1" ]]; then "$HERE/../_shared/emulator/stop-emulator.sh" "$EMULATOR_PORT" >/dev/null 2>&1 || true; fi
  [[ $rc == 0 ]] && printf '\nteardown complete\n'
  exit $rc
}
trap cleanup EXIT

# Start clean in case a previous run was interrupted.
delete_all_prefixed >/dev/null 2>&1 || true

step "1. Create a general-purpose CA and a service-affiliated CA (affiliation: $AFFILIATION_CODE)"
GP="$(create_general_purpose "${NAME_PREFIX}-general")"
SA="$(create_service_affiliated "${NAME_PREFIX}-affiliated")"
log "general-purpose:     $GP"
log "service-affiliated:  $SA"
activate_root_ca "$GP"
activate_root_ca "$SA"

step "2. DescribeCertificateAuthority side by side"
side_by_side "$GP" "$SA"

step "3. Does the API check the affiliation fields?"
try_cmd pca create-certificate-authority --certificate-authority-configuration "$(ca_config "${NAME_PREFIX}-bad1")" \
  --certificate-authority-type ROOT --usage-mode SERVICE_AFFILIATED
log "SERVICE_AFFILIATED without --service-affiliation:"; log "  $(error_line "$TRY_OUT")"
[[ "$TRY_RC" != 0 ]] && note_result ENFORCED "SERVICE_AFFILIATED needs a ServiceAffiliation"
try_cmd pca create-certificate-authority --certificate-authority-configuration "$(ca_config "${NAME_PREFIX}-bad2")" \
  --certificate-authority-type ROOT --service-affiliation "ServiceAffiliationCode=$AFFILIATION_CODE"
log "ServiceAffiliation on a general-purpose CA:"; log "  $(error_line "$TRY_OUT")"
[[ "$TRY_RC" != 0 ]] && note_result ENFORCED "ServiceAffiliation only with SERVICE_AFFILIATED"
try_cmd pca create-certificate-authority --certificate-authority-configuration "$(ca_config "${NAME_PREFIX}-bad3")" \
  --certificate-authority-type ROOT --usage-mode SERVICE_AFFILIATED --service-affiliation ServiceAffiliationCode=NOT_A_SERVICE \
  --query CertificateAuthorityArn --output text
if [[ "$TRY_RC" == 0 ]]; then
  log "Unknown code NOT_A_SERVICE: accepted ($TRY_OUT)"
  note_result ACCEPTED "any ServiceAffiliationCode (real AWS lists only $AFFILIATION_CODE)"
else
  log "Unknown code NOT_A_SERVICE: $(error_line "$TRY_OUT")"
  note_result ENFORCED "ServiceAffiliationCode is validated"
fi

step "4. Associate a resource, then list the associations"
log "associated resource (placeholder ARN): $RESOURCE_ARN"
try_cmd pca create-certificate-authority-association --certificate-authority-arn "$GP" --associated-resource-arn "$RESOURCE_ARN"
log "Associate with the general-purpose CA:"; log "  $(error_line "$TRY_OUT")"
[[ "$TRY_RC" != 0 ]] && note_result ENFORCED "associations only on a service-affiliated CA"
pca create-certificate-authority-association --certificate-authority-arn "$SA" --associated-resource-arn "$RESOURCE_ARN"
log "Associate with the service-affiliated CA: OK"
pca list-certificate-authority-associations --certificate-authority-arn "$SA" --output json
# a second CA for the same resource
SA2="$(create_service_affiliated "${NAME_PREFIX}-affiliated-2")"
try_cmd pca create-certificate-authority-association --certificate-authority-arn "$SA2" --associated-resource-arn "$RESOURCE_ARN"
log "Same resource, second CA:"; log "  $(error_line "$TRY_OUT" | cut -c1-200)"
[[ "$TRY_RC" != 0 ]] && note_result ENFORCED "one resource, one CA"

step "5. Issue an end-entity certificate directly, as the plain caller"
for pair in "general-purpose:$GP" "service-affiliated:$SA"; do
  label="${pair%%:*}"; arn="${pair#*:}"
  set +e; out="$(issue_end_entity "$arn")"; rc=$?; set -e
  if [[ $rc == 0 ]]; then log "$label CA: ISSUED  $(printf '%s' "$out" | sed 's|.*/certificate/|.../certificate/|')"
  else log "$label CA: REFUSED  $(error_line "$out")"; fi
  if [[ "$label" == "service-affiliated" ]]; then
    if [[ $rc == 0 ]]; then note_result ACCEPTED "caller can issue an end-entity cert from a service-affiliated CA (docs: only the affiliated service can)"
    else note_result ENFORCED "caller cannot issue from a service-affiliated CA"; fi
  fi
done

step "6. Delete the service-affiliated CA while it is associated"
pca update-certificate-authority --certificate-authority-arn "$SA" --status DISABLED
log "CA disabled (a CA must be DISABLED before it can be deleted)."
try_cmd pca delete-certificate-authority --certificate-authority-arn "$SA" --permanent-deletion-time-in-days "$DELETE_DAYS"
if [[ "$TRY_RC" != 0 ]]; then
  log "REFUSED: $(error_line "$TRY_OUT")"
  note_result ENFORCED "delete refused while associated"
else
  log "ACCEPTED: status is now $(ca_field "$SA" Status), although an association exists."
  warn "Gap: the Emulator does not block deletion while associated. The docs say the console always blocks it and the API blocks it depending on the affiliation. Restoring the CA to continue."
  note_result ACCEPTED "delete CA while associated (docs: blocked, always in the console)"
  pca restore-certificate-authority --certificate-authority-arn "$SA"
  log "Restored: status $(ca_field "$SA" Status)"
fi

step "7. Remove the association, then delete the CA"
pca delete-certificate-authority-association --certificate-authority-arn "$SA" --associated-resource-arn "$RESOURCE_ARN"
log "Associations left: $(pca list-certificate-authority-associations --certificate-authority-arn "$SA" --query 'length(Associations)' --output text)"
pca delete-certificate-authority --certificate-authority-arn "$SA" --permanent-deletion-time-in-days "$DELETE_DAYS"
log "Service-affiliated CA status: $(ca_field "$SA" Status)  (restorable until $(ca_field "$SA" RestorableUntil))"

step "Summary: what the Emulator enforces and what it accepts"
printf '%s' "$SUMMARY"
