#!/usr/bin/env bash
# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
# Offline checks: no Docker, no AWS, no model calls.
#   tests/run-tests.sh
# Script syntax, the parsers and project patcher (unit tests), and the shape of the box config,
# policy and patches that the demo depends on.
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
export PYTHONDONTWRITEBYTECODE=1
FAILS=0
check() { local d="$1"; shift; if "$@" >/dev/null 2>&1; then printf 'ok    %s\n' "$d"; else printf 'FAIL  %s\n' "$d"; FAILS=$((FAILS + 1)); fi; }

for f in "$HERE"/*.sh "$HERE"/tests/*.sh; do check "bash -n $(basename "$f")" bash -n "$f"; done
for f in "$HERE"/local/*.py "$HERE"/patches/apply.py; do
  check "python3 compiles $(basename "$f")" python3 -c "import ast,sys; ast.parse(open(sys.argv[1]).read())" "$f"
done
check "unit tests: decisions, sse_text, apply, fetch_release" python3 "$HERE/tests/test_parsers.py"

# Shapes the demo depends on
check "policy.dw permits api.github.com only" bash -c "grep -q 'api.github.com' '$HERE/local/policy.dw' && ! grep -q 'example.com' '$HERE/local/policy.dw'"
check "allow-example.dw permits example.com connect and request" bash -c "grep -q 'net:connect' '$HERE/local/allow-example.dw' && grep -q 'http:request' '$HERE/local/allow-example.dw' && grep -q 'example.com' '$HERE/local/allow-example.dw'"
check "box.toml runs fetch_sites.py for github and example" grep -q '"/demo/fetch_sites.py", "github", "example"' "$HERE/local/box.toml"
check "box.toml keeps state in /state, policy beside it" bash -c "grep -q '^box_dir = \"/state\"' '$HERE/local/box.toml' && grep -q '^policy = \"policy.dw\"' '$HERE/local/box.toml'"
check "profile patch is the documented [egress.github] entry" bash -c "grep -qx '\[egress.github\]' '$HERE/patches/profile_allow_github.toml' && grep -qx 'destinations = \[\"api.github.com\"\]' '$HERE/patches/profile_allow_github.toml'"
check "fetch_site tool matches the AgentCore guide (two fixed sites)" bash -c "grep -q 'https://api.github.com/zen' '$HERE/patches/fetch_site_tool.py' && grep -q 'tools.append(fetch_site)' '$HERE/patches/fetch_site_tool.py'"
check "every script that talks to AWS drops Emulator settings first" bash -c "grep -q 'leave_emulator_env' '$HERE/lib.sh' && grep -q 'aws_env' '$HERE/run.sh' && grep -q 'aws_env' '$HERE/teardown.sh' && grep -q 'aws_env' '$HERE/verify.sh'"
check "teardown deletes log groups by full name, never by prefix" bash -c "! grep -E 'delete-log-group.*prefix|log-group-name-prefix.*delete' '$HERE/teardown.sh'"
check "config.example.yaml keeps the shared Emulator port default" grep -q '^emulator_port: 9297' "$HERE/config.example.yaml"
check "agentcore-cli lockfile pins @aws/agentcore, every package from the npm registry with an integrity hash" python3 -c "
import json,sys
pk = json.load(open(sys.argv[1]))['packages']
assert pk['node_modules/@aws/agentcore']['version'] == '1.6.0'
for k, v in pk.items():
    if k and not v.get('inBundle'):
        assert v['resolved'].startswith('https://registry.npmjs.org/') and v['integrity'].startswith('sha512-'), k
" "$HERE/agentcore-cli/package-lock.json"
check "setup.sh installs the CLI with npm ci from the lockfile" bash -c "grep -q 'npm ci ' '$HERE/setup.sh' && ! grep -q 'npm install' '$HERE/setup.sh'"
check "setup.sh pins the Box installer to a tag and a SHA-256, never main" bash -c "grep -q 'BOX_INSTALLER_SHA256=\"344d82f2' '$HERE/setup.sh' && ! grep -q '/main/install.sh' '$HERE/setup.sh'"
check "fetch_release.py pins the Box Core SHA-256 and uses the data filter" bash -c "grep -q '24638fcd01a071d4' '$HERE/local/fetch_release.py' && grep -q 'filter=\"data\"' '$HERE/local/fetch_release.py'"  # pragma: allowlist secret
check "teardown removes a stack only when run.sh recorded its ID" bash -c "grep -q 'STACK_OWNED' '$HERE/teardown.sh' && grep -q 'LIVE_STACK_ID' '$HERE/teardown.sh'"
check "teardown removes only labelled containers and only inside a work dir it owns" bash -c "grep -q 'CONTAINER_LABEL' '$HERE/teardown.sh' && grep -q 'can_delete_in_work' '$HERE/teardown.sh' && grep -q -- '--label \"\$CONTAINER_LABEL\"' '$HERE/run.sh'"
check "run.sh refuses to deploy over a stack it did not create" grep -q 'this demo did not create it' "$HERE/run.sh"
check "operator policy has no Resource * on write actions and no iam:PassRole" python3 -c "
import json,sys
doc = json.load(open(sys.argv[1]))
for st in doc['Statement']:
    acts = st['Action'] if isinstance(st['Action'], list) else [st['Action']]
    assert 'iam:PassRole' not in acts and not any(a.endswith(':*') for a in acts), st['Sid']
    if st['Resource'] == '*':
        assert all(a.split(':')[1].startswith(('List', 'Describe')) for a in acts), st['Sid']
" "$HERE/docs/operator-policy.json"
check "run.sh --help works" bash "$HERE/run.sh" --help
check "no config.yaml, node_modules, out/ or __pycache__ committed" bash -c "[[ ! -e '$HERE/config.yaml' && ! -e '$HERE/node_modules' && ! -e '$HERE/out' ]] && [[ -z \"\$(find '$HERE' -name __pycache__)\" ]]"

echo
if [[ "$FAILS" == "0" ]]; then echo "All checks passed."; else echo "$FAILS check(s) failed."; exit 1; fi
