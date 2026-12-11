#!/usr/bin/env bash
# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
# Creates the constellation connections: lead -> checkout team and lead -> payments team (flat, one lead).
#
#   scripts/connect_constellation.sh [--profile NAME] [--region NAME] [--config FILE]
#
# A connection has two sides and each side needs a registered constellation role, so for every connection this
# runs, per side:  aws devops-agent register-service --service agentspace   (registers that space's role)
#                  aws devops-agent associate-service --configuration agentspace={targetAgentSpaceArn,relationshipType}
# The lead side uses relationshipType=lead (the other space is its member); the member side uses member.
# Safe to run again: a service registration with the same name is reused. Costs nothing (no agent time).
# UNVERIFIED: how registered services and associations pair up was not run against the service yet.
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PROFILE_FLAG=""; REGION_FLAG=""; CONFIG_FILE=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    --profile) PROFILE_FLAG="${2:?}"; shift ;;
    --region) REGION_FLAG="${2:?}"; shift ;;
    --config) CONFIG_FILE="${2:?}"; shift ;;
    -h|--help) sed -n '4,13p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "Unknown option '$1'. Try --help." >&2; exit 2 ;;
  esac; shift
done
# shellcheck source=../lib.sh
source "$HERE/lib.sh"
use_real_aws; mkdir -p "$OUT"; load_stack

# service_for NAME ROLE_ARN -> prints the registered service id (registers it when missing)
service_for() {
  local name="$1" role="$2" id
  aws devops-agent list-services --filter-service-type agentspace --output json > "$OUT/services.json"
  # Prints "serviceId<TAB>assumableRoleArn" of the registration with this name (the role field is searched for
  # anywhere in the entry, because the exact response shape is unverified; it is empty when not found).
  local found existing_role
  found="$(python3 -c "
import json,sys
def role(o):
    if isinstance(o,dict):
        if isinstance(o.get('assumableRoleArn'),str): return o['assumableRoleArn']
        for v in o.values():
            r=role(v)
            if r: return r
    elif isinstance(o,list):
        for v in o:
            r=role(v)
            if r: return r
    return ''
n=sys.argv[1]
s=next((s for s in json.load(open(sys.argv[2])).get('services',[]) if s.get('name')==n),None)
if s: print(s.get('serviceId','')+'\t'+role(s))" "$name" "$OUT/services.json")"
  id="${found%%$'\t'*}"; existing_role="${found#*$'\t'}"
  if [[ -n "$id" ]]; then
    # Never reuse a registration with the demo's name that assumes some other role.
    if [[ -z "$existing_role" ]]; then warn "Could not read the role of the existing service $name ($id); reusing it, check it is $role."
    elif [[ "$existing_role" != "$role" ]]; then die "The existing service $name ($id) assumes $existing_role, not $role. It is not this demo's: deregister it or change name_prefix."; fi
  fi
  if [[ -z "$id" ]]; then
    aws devops-agent register-service --service agentspace --name "$name" \
      --service-details "agentspace={assumableRoleArn=$role}" --tags demo=reinvent-2026-recap --output json > "$OUT/register-$name.json"
    id="$(python3 -c "import json,sys;print(json.load(open(sys.argv[1])).get('serviceId',''))" "$OUT/register-$name.json")"
  fi
  [[ -n "$id" ]] || die "Could not read a service id for $name (see $OUT/register-$name.json)."
  printf '%s' "$id"
}

# connect SIDE_LABEL SPACE_ID SPACE_ROLE TARGET_ARN RELATIONSHIP
connect() {
  local label="$1" space="$2" role="$3" target="$4" rel="$5" sid
  sid="$(service_for "$PREFIX-$label" "$role")"
  info "$label: space $space is the $rel of $target (service $sid)"
  aws devops-agent associate-service --agent-space-id "$space" --service-id "$sid" \
    --configuration "agentspace={targetAgentSpaceArn=$target,relationshipType=$rel}" --output json > "$OUT/associate-$label.json"
  ok "$label side created"
}

connect lead-to-checkout    "$LEAD_ID"     "$LEAD_ROLE"     "$CHECKOUT_ARN" lead
connect checkout-to-lead    "$CHECKOUT_ID" "$CHECKOUT_ROLE" "$LEAD_ARN"     member
connect lead-to-payments    "$LEAD_ID"     "$LEAD_ROLE"     "$PAYMENTS_ARN" lead
connect payments-to-lead    "$PAYMENTS_ID" "$PAYMENTS_ROLE" "$LEAD_ARN"     member
echo "Status can take several minutes to turn Active. Check: scripts/show_connections.sh"
