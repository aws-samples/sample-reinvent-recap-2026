#!/usr/bin/env bash
# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
# Offline checks: no Docker, no AWS account, no network.
#   tests/run-tests.sh
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
FAILS=0
check() { local d="$1"; shift; if "$@" >/dev/null 2>&1; then printf 'ok    %s\n' "$d"; else printf 'FAIL  %s\n' "$d"; FAILS=$((FAILS + 1)); fi; }

for f in "$HERE"/*.sh "$HERE"/tests/*.sh; do check "bash -n $(basename "$f")" bash -n "$f"; done

shape_check() {
  ( CONFIG_FILE=/dev/null; source "$HERE/lib.sh"
    policy_json | python3 -c '
import json, sys
p = json.load(sys.stdin)
assert p["name"] == "r095-deny-package" and 1 <= len(p["rules"]) <= 5
r = p["rules"][0]
assert r["enforcementMode"] == "ENFORCE" and r["ruleId"] == "deny-named-package"
c = r["denyWhen"]["allOf"][0]
assert c["signal"] == "PACKAGE_IDENTITY" and c["operator"] == "MATCHES"
assert c["value"]["packageIdentity"] == {"ecosystem": "npm", "name": "is-odd"}'
    exception_json arn:aws:continuum:us-east-1:123456789012:supply-chain-policy/abc123 | python3 -c '
import json, re, sys
e = json.load(sys.stdin)
assert e["ruleIds"] == ["deny-named-package"] and e["package"] == {"ecosystem": "npm", "name": "is-odd"}
assert e["policyArn"].startswith("arn:aws:continuum:") and e["justification"]
assert re.match(r"^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\dZ$", e["expiresAt"])' )
}
check "policy and exception requests have the shape AWS accepts" shape_check

config_check() {
  ( d="$(mktemp -d)"; printf 'package_to_block: left-pad   # comment\nname_prefix: "xyz"\n' >"$d/c.yaml"
    CONFIG_FILE="$d/c.yaml"; source "$HERE/lib.sh"
    [[ "$PKG" == "left-pad" && "$POLICY_NAME" == "xyz-deny-package" && "$EXCEPTION_NAME" == "xyz-allow-package" ]]; r=$?
    rm -rf "$d"; exit $r )
}
check "config.yaml overrides the package and the name prefix" config_check
bad_config_check() { # KEY VALUE -> lib.sh must refuse it
  ( d="$(mktemp -d)"; printf '%s: %s\n' "$1" "$2" >"$d/c.yaml"
    CONFIG_FILE="$d/c.yaml" bash -c "source '$HERE/lib.sh'" >/dev/null 2>&1; r=$?
    rm -rf "$d"; [[ "$r" != 0 ]] )
}
check "config.yaml with a quote in package_to_block is refused" bad_config_check package_to_block "is-odd'x"
check "config.yaml with a space in name_prefix is refused" bad_config_check name_prefix '"a b"'
check "config.yaml with a bad region is refused" bad_config_check region 'us-east-1;x'
check "run.sh without a mode prints help and exits non-zero" bash -c "! bash '$HERE/run.sh' >/dev/null 2>&1"
# exit 2 with the usage text, even with no AWS CLI on PATH (the command is checked first)
check "policy.sh without a command prints help and exits 2" bash -c "out=\"\$(PATH=/usr/bin:/bin bash '$HERE/policy.sh' 2>&1 </dev/null)\"; [[ \$? == 2 && \"\$out\" == *create-policy* ]]"
check "sample-app/package.json is valid JSON without dependencies" python3 -c "import json; p=json.load(open('$HERE/sample-app/package.json')); assert 'dependencies' not in p"

echo
if [[ "$FAILS" == "0" ]]; then echo "All checks passed."; else echo "$FAILS check(s) failed."; exit 1; fi
