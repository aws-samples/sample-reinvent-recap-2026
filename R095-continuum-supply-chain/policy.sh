#!/usr/bin/env bash
# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
# Create, show or remove the demo's custom supply chain policy and exception (real AWS).
#
#   ./policy.sh create-policy       a policy with one rule that denies the package_to_block package
#   ./policy.sh create-exception    an exception that lets that package through (needs the policy)
#   ./policy.sh delete-exception
#   ./policy.sh delete-policy
#   ./policy.sh status              what exists now, and the last decisions for the package
#
# All calls are idempotent: creating something that exists, or deleting something that does not, is fine.
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib.sh
source "$HERE/lib.sh"

cmd="${1:-}"
case "$cmd" in
  create-policy|create-exception|delete-exception|delete-policy|status) ;;
  *) sed -n '4,13p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; exit 2 ;;
esac
require_cmd aws
use_real
tmp="$(mktemp -d "${TMPDIR:-/tmp}/r095-pol.XXXXXX")"; trap 'rm -rf "$tmp"' EXIT

case "$cmd" in
  create-policy)
    id="$(find_policy_id)"
    if [[ -n "$id" ]]; then info "Policy $POLICY_NAME already exists ($id)"; exit 0; fi
    other="$(other_custom_policies)"
    [[ -z "$other" ]] || die "This account already has a customer managed policy in $REGION ($other). The service allows one per Region, and the demo does not change it. Use another Region or account."
    policy_json >"$tmp/policy.json"
    id="$(aws continuum create-supply-chain-policy --policy "file://$tmp/policy.json" \
          --tags "$TAG_KEY=$TAG_VALUE" --client-token "$(client_token policy)" --query id --output text)"
    ok "Created policy $POLICY_NAME ($id): denies npm package '$PKG' (rule $RULE_ID, ENFORCE)"
    ;;
  create-exception)
    pid="$(find_policy_id)"; [[ -n "$pid" ]] || die "No policy $POLICY_NAME yet. Run: ./policy.sh create-policy"
    eid="$(find_exception_id)"
    if [[ -n "$eid" ]]; then info "Exception $EXCEPTION_NAME already exists ($eid)"; exit 0; fi
    arn="$(aws continuum list-supply-chain-policies --query "policies[?policy.name=='$POLICY_NAME'].policy.arn | [0]" --output text)"
    exception_json "$arn" >"$tmp/exception.json"
    eid="$(aws continuum create-supply-chain-policy-exception --exception "file://$tmp/exception.json" \
          --tags "$TAG_KEY=$TAG_VALUE" --client-token "$(client_token exc)" --query id --output text)"
    ok "Created exception $EXCEPTION_NAME ($eid): '$PKG' skips rule $RULE_ID for 1 day"
    ;;
  delete-exception)
    eid="$(find_exception_id)"
    if [[ -z "$eid" ]]; then info "No exception $EXCEPTION_NAME"; exit 0; fi
    aws continuum delete-supply-chain-policy-exception --id "$eid" >/dev/null
    ok "Deleted exception $EXCEPTION_NAME ($eid)"
    ;;
  delete-policy)
    id="$(find_policy_id)"
    if [[ -z "$id" ]]; then info "No policy $POLICY_NAME"; exit 0; fi
    aws continuum delete-supply-chain-policy --id "$id" >/dev/null
    ok "Deleted policy $POLICY_NAME ($id)"
    ;;
  status)
    echo "Policies:";   aws continuum list-supply-chain-policies --query 'policies[].[policy.name || managedPolicy.name, policy.id || managedPolicy.id]' --output text | sed 's/^/  /'
    echo "Exceptions:"; aws continuum list-supply-chain-policy-exceptions --query 'exceptions[].[name,status,expiresAt]' --output text | sed 's/^/  /'
    echo "Latest decisions for '$PKG':"
    aws continuum list-package-decisions --max-items 200 \
      --query "decisions[?contains(canonicalPurl, 'pkg:npm/$PKG@')].[evaluatedAt,canonicalPurl,evaluatedAction,enforcementAction,reason] | [:3]" --output text | grep -v '^None$' | sed 's/^/  /' || true
    ;;
  *) sed -n '4,13p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; exit 2 ;;
esac
