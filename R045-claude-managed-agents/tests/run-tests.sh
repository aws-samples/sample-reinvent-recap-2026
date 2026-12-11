#!/usr/bin/env bash
# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
# Offline checks: no Docker, no AWS account.
#   tests/run-tests.sh
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
FAILS=0
check() { local d="$1"; shift; if "$@" >/dev/null 2>&1; then printf 'ok    %s\n' "$d"; else printf 'FAIL  %s\n' "$d"; FAILS=$((FAILS + 1)); fi; }

for f in "$HERE"/*.sh "$HERE"/tests/*.sh; do check "bash -n $(basename "$f")" bash -n "$f"; done
check "python files compile" python3 -m py_compile "$HERE"/src/*.py "$HERE"/data/make_sales.py
check "unit tests (SSE, events, SigV4 shape, request bodies, summary check)" python3 "$HERE/tests/test_offline.py"
check "data/sales.csv matches make_sales.py" bash -c "python3 '$HERE/data/make_sales.py' >/dev/null && git -C '$HERE' diff --quiet -- data/sales.csv || [ ! -d '$HERE/../.git' ]"
check "run.sh --dry-run prints the three request bodies" bash -c "'$HERE/run.sh' --dry-run | python3 -c 'import json,sys; d=json.load(sys.stdin); assert len(d)==3'"
check "run.sh --emulator explains and exits 0" "$HERE/run.sh" --emulator
check "run.sh -h prints help" bash -c "'$HERE/run.sh' -h | grep -q dry-run"
check "teardown.sh -h prints help" bash -c "'$HERE/teardown.sh' -h | grep -q Safe"
check "run.sh rejects unknown options" bash -c "! '$HERE/run.sh' --nope"
check "dockerfile targets linux/arm64 only" grep -q -- '--platform=linux/arm64' "$HERE/image/Dockerfile"

# Bundle pin: a zip is accepted only when its SHA-256 equals the pinned bundle_sha256 (no AWS, no network).
TMP="$(mktemp -d)"; trap 'rm -rf "$TMP"' EXIT
printf 'not the reviewed bundle' > "$TMP/bad.zip"
printf 'a stand-in bundle' > "$TMP/good.zip"
GOOD_SHA="$(shasum -a 256 "$TMP/good.zip" | cut -d' ' -f1)"
printf 'bundle_sha256: %s\n' "$GOOD_SHA" > "$TMP/config.yaml"
pin() { bash -c 'HERE="$1"; CONFIG_FILE="$2"; source "$1/lib.sh"; shift 2; bundle_matches "$@"' _ "$HERE" "$TMP/config.yaml" "$@"; }
check "lib.sh pins a 64-hex bundle_sha256 by default" bash -c "grep -Eq 'cfg_get bundle_sha256 [0-9a-f]{64}' '$HERE/lib.sh'"
check "bundle_matches accepts the pinned zip" pin "$TMP/good.zip"
if pin "$TMP/bad.zip"; then printf 'FAIL  bundle_matches refuses a tampered zip\n'; FAILS=$((FAILS + 1)); else printf 'ok    bundle_matches refuses a tampered zip\n'; fi
if pin "$TMP/missing.zip"; then printf 'FAIL  bundle_matches refuses a missing zip\n'; FAILS=$((FAILS + 1)); else printf 'ok    bundle_matches refuses a missing zip\n'; fi
printf 'bundle_sha256: nothex\n' > "$TMP/badcfg.yaml"
if bash -c 'HERE="$1"; CONFIG_FILE="$2"; source "$1/lib.sh"' _ "$HERE" "$TMP/badcfg.yaml" >/dev/null 2>&1; then
  printf 'FAIL  lib.sh rejects a malformed bundle_sha256\n'; FAILS=$((FAILS + 1)); else printf 'ok    lib.sh rejects a malformed bundle_sha256\n'; fi
printf 'bundle_url: http://example.com/bundle.zip\n' > "$TMP/httpcfg.yaml"
if bash -c 'HERE="$1"; CONFIG_FILE="$2"; source "$1/lib.sh"' _ "$HERE" "$TMP/httpcfg.yaml" >/dev/null 2>&1; then
  printf 'FAIL  lib.sh rejects a non-https bundle_url\n'; FAILS=$((FAILS + 1)); else printf 'ok    lib.sh rejects a non-https bundle_url\n'; fi
# Ownership tag: per-demo value; the old shared value is accepted only on r045-* names.
filt() { bash -c 'HERE="$1"; source "$1/lib.sh"; owner_filter "$2"' _ "$HERE" "$1"; }
check "ownership tag value is per-demo" bash -c "grep -q 'OWNER_VALUE=\"r045-claude-managed-agents\"' '$HERE/lib.sh'"
tcase() { if [[ "$2" == "1" ]]; then printf 'ok    %s\n' "$1"; else printf 'FAIL  %s\n' "$1"; FAILS=$((FAILS + 1)); fi; }
f_other="$(filt someone-elses-bucket)"; f_ours="$(filt r045-cma-x)"
r=0; [[ "$f_other" == *"Value=='r045-claude-managed-agents'"* && "$f_ours" == *"Value=='r045-claude-managed-agents'"* ]] && r=1
tcase "owner_filter accepts the per-demo value on any name" "$r"
r=0; [[ "$f_ours" == *"Value=='reinvent-2026-recap'"* ]] && r=1
tcase "owner_filter accepts the legacy value on r045-* names" "$r"
r=0; [[ "$f_other" != *reinvent-2026-recap* ]] && r=1
tcase "owner_filter refuses the legacy value on other names" "$r"
check "agent and session bodies carry the per-demo tag" bash -c "'$HERE/run.sh' --dry-run | python3 -c 'import json,sys; d=json.load(sys.stdin); assert all(d[k][\"tags\"]=={\"demo\":\"r045-claude-managed-agents\"} for k in (\"POST /agents\",\"POST /sessions\"))'"
check "setup.sh and teardown.sh gate on the ownership tag" bash -c "grep -q 'bucket_state' '$HERE/setup.sh' && grep -q 'stack_state' '$HERE/setup.sh' && grep -q 'BUCKET_STATE' '$HERE/teardown.sh' && grep -q 'STACK_STATE' '$HERE/teardown.sh'"

echo
if [[ "$FAILS" == "0" ]]; then echo "All checks passed."; else echo "$FAILS check(s) failed."; exit 1; fi
