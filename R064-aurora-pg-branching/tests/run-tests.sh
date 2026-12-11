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
check "python helpers compile" python3 -m py_compile "$HERE/lambda/payload.py" "$HERE/lambda/handler.py"
check "statement splitter, request builder and environment merge" python3 "$HERE/tests/test_payload.py"
check "runner refuses caller-supplied hosts and credentials, verifies TLS" python3 "$HERE/tests/test_handler.py"
# Real pg8000 at the setup.sh pin (uv fetches it once into its cache; the test itself uses no network).
PG8000_PIN="$(grep -oE 'pg8000==[0-9][0-9.]*' "$HERE/setup.sh" | head -n 1)"
if command -v uv >/dev/null 2>&1; then
  check "runner works with the real $PG8000_PIN and keeps TLS mandatory" \
    uv run --quiet --no-project --python 3.12 --with "$PG8000_PIN" python "$HERE/tests/test_pg8000_pin.py"
else
  printf 'skip  real %s test (uv not installed)\n' "$PG8000_PIN"
fi
check "run.sh without a mode prints help and exits non-zero" bash -c "! bash '$HERE/run.sh' >/dev/null 2>&1"
check "run.sh -h exits 0" bash "$HERE/run.sh" -h
# Request shapes verified against the preview API on 2026-12-07:
check "child branch is created WITHOUT --ttl-seconds (API rejects TtlSeconds with SourceBranchName)" \
  bash -c "grep -A2 -- '--source-branch-name \"\$BRANCH\"' '$HERE/run.sh' | grep -vq -- '--ttl-seconds'"
check "parent cluster is created without the Data API (CreateBranch rejects clusters with it)" \
  bash -c "! grep -q -- '--enable-http-endpoint' '$HERE/setup.sh'"
check "parent cluster is encrypted at rest unless config says storage_encrypted: false" \
  bash -c "grep -qF 'ENC_FLAG=\"--storage-encrypted\"' '$HERE/setup.sh' && grep -qF 'cfg_get storage_encrypted true' '$HERE/lib.sh'"
check "parent and runner use dedicated security groups, never the default" \
  bash -c "grep -qF -- '--vpc-security-group-ids \"\$DB_SG\"' '$HERE/setup.sh' && grep -qF 'SecurityGroupIds=\$SQL_SG' '$HERE/setup.sh'"
check "no password or host travels in the runner payload" \
  bash -c "! grep -qiE 'PGPASSWORD|load_creds' '$HERE/lib.sh' '$HERE/run.sh' '$HERE/setup.sh' '$HERE/lambda/payload.py'"
check "teardown checks the demo tag before deleting" \
  bash -c "grep -qF 'o_cluster; then had_cluster=1' '$HERE/teardown.sh' && grep -qF 'o_lambda;  then had_lambda=1' '$HERE/teardown.sh' && grep -qF 'o_role;    then had_role=1' '$HERE/teardown.sh'"
check "parent uses Serverless v2 with a 0 ACU minimum" grep -q 'MinCapacity=0' "$HERE/setup.sh"
check "every create call is tagged demo=reinvent-2026-recap" python3 "$HERE/tests/check_tags.py"
check "cluster is deleted without a final snapshot" grep -q 'delete-db-cluster .*--skip-final-snapshot' "$HERE/teardown.sh"
check "real-AWS scripts leave the Emulator environment first" grep -q 'leave_emulator_env' "$HERE/lib.sh"
check "config.example.yaml committed default Emulator port is 9297" grep -q '^emulator_port: 9297' "$HERE/config.example.yaml"

echo
if [[ "$FAILS" == "0" ]]; then echo "All checks passed."; else echo "$FAILS check(s) failed."; exit 1; fi
