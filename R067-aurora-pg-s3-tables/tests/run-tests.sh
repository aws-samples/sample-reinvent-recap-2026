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
check "run.sh without a mode prints help and exits non-zero" bash -c "! bash '$HERE/run.sh' >/dev/null 2>&1"
check "run.sh -h exits 0" bash "$HERE/run.sh" -h
check "run.sh --emulator explains there is no Emulator mode" bash -c "bash '$HERE/run.sh' --emulator | grep -q 'No Emulator mode'"
check "teardown.sh -h exits 0" bash "$HERE/teardown.sh" -h
check "teardown.sh rejects --check with --all" bash -c "! bash '$HERE/teardown.sh' --check --all >/dev/null 2>&1"

# Request shapes taken from the Aurora User Guide tutorial "Integration with Amazon S3 Tables"
check "parameter group sets the four logical replication parameters" bash -c "
  grep -q 'rds.logical_replication,ParameterValue=1' '$HERE/setup.sh' &&
  grep -q 'aurora.enhanced_logical_replication,ParameterValue=1' '$HERE/setup.sh' &&
  grep -q 'aurora.logical_replication_backup,ParameterValue=0' '$HERE/setup.sh' &&
  grep -q 'aurora.logical_replication_globaldb,ParameterValue=0' '$HERE/setup.sh'"
check "source table has a primary key and an ssn column" bash -c "grep -q 'id INT PRIMARY KEY' '$HERE/sql/01-source-table.sql' && grep -q 'ssn' '$HERE/sql/01-source-table.sql'"
check "data rules: prefix and exclude all, include the database, then exclude ssn (in that order)" python3 "$HERE/tests/check_rules.py"
check "bucket policy template is valid JSON and uses the export.rds.amazonaws.com principal" python3 -c "
import json,sys
p=json.load(open('$HERE/policy/table-bucket-policy.json.tmpl'))
assert len(p['Statement'])==2
for s in p['Statement']:
    assert s['Principal']=={'Service':'export.rds.amazonaws.com'}
    assert all(a.startswith('s3tables:') for a in s['Action'])
    assert 'aws:SourceArn' in json.dumps(s['Condition']) and 'aws:SourceAccount' in json.dumps(s['Condition'])
bucket=p['Statement'][0]['Action']
assert 's3tables:ListNamespaces' in bucket and 's3tables:DeleteNamespace' in bucket, 'delete-integration hangs in deleting without these'"
check "catalog template is valid JSON" python3 -c "import json; json.load(open('$HERE/athena/s3tablescatalog.json'))"
check "catalog recipe does not set AllowFullTableExternalDataAccess (template and printed steps)" bash -c "
  python3 -c \"import json; c=json.load(open('$HERE/athena/s3tablescatalog.json'))['CatalogInput']; assert 'AllowFullTableExternalDataAccess' not in c and 'FederatedCatalog' in c\" &&
  ! grep -rq AllowFullTableExternalDataAccess '$HERE/athena' '$HERE/lib.sh' '$HERE/run.sh' '$HERE/setup.sh'"
check "every create call is tagged demo=reinvent-2026-recap" python3 "$HERE/tests/check_tags.py"
check "setup.sh never enables the account-wide setting (no glue create-catalog call)" bash -c "! grep -v '^ *#' '$HERE/setup.sh' '$HERE/run.sh' '$HERE/teardown.sh' | grep -v 'echo\\|print_enable\\|cat <<' | grep -q 'aws glue create-catalog'"
check "cluster is deleted without a final snapshot" grep -q 'delete-db-cluster .*--skip-final-snapshot' "$HERE/teardown.sh"
check "teardown follows the tutorial order: integration, tables, namespaces, bucket, instance, cluster, parameter group" python3 "$HERE/tests/check_order.py"
check "teardown deletes only tagged resources; cluster has its own security group and encrypted storage; no account ID" python3 -B "$HERE/tests/check_safety.py"
check "real-AWS scripts leave the Emulator environment first" grep -q 'leave_emulator_env' "$HERE/lib.sh"
check "no secret or password is printed (no get-secret-value in the scripts)" bash -c "! grep -q 'get-secret-value' '$HERE'/*.sh"

# Security review fixes
BAD_CFG="$(mktemp)"; trap 'rm -f -- "$BAD_CFG"' EXIT
printf 'name_prefix: "r067/x&y"\n' > "$BAD_CFG"
check "lib.sh rejects a name_prefix with / or &" bash -c "! bash '$HERE/run.sh' --emulator --config '$BAD_CFG'"
check "run.sh rejects a non-numeric --max-wait" bash -c "! bash '$HERE/run.sh' --emulator --max-wait 'a[0]'"
check "lib.sh validates target_prefix, database, the ACU range and the results bucket name" bash -c "
  grep -q 'target_prefix .* must match' '$HERE/lib.sh' && grep -q 'database .* must match' '$HERE/lib.sh' &&
  grep -q 'min_acu and max_acu must be numbers' '$HERE/lib.sh' && grep -q 'athena_results_bucket .* is not a valid' '$HERE/lib.sh'"
check "scratch folder is mktemp -d, mode 700, removed on exit" bash -c "
  grep -q 'SCRATCH=\"\$(mktemp -d' '$HERE/lib.sh' && grep -q 'chmod 700 \"\$SCRATCH\"' '$HERE/lib.sh' && grep -q \"trap 'rm -rf -- \\\"\\\$SCRATCH\\\"' EXIT\" '$HERE/lib.sh'"
check "setup.sh and teardown.sh show the account and ask before acting" bash -c "
  grep -q '^confirm_target ' '$HERE/setup.sh' && grep -q '^confirm_target ' '$HERE/teardown.sh' && grep -q -- '--yes) YES=1' '$HERE/teardown.sh'"
check "teardown.sh exits non-zero when something is left" bash -c "grep -q 'die \"Teardown incomplete' '$HERE/teardown.sh' && ! grep -q 'then td_left ' '$HERE/teardown.sh'"
check "setup.sh waits for the integration at most 60 polls" grep -q 'WAITS -le 60' "$HERE/setup.sh"
check "setup.sh checks the data rules are valid JSON before create-integration" grep -q 'json.loads(sys.argv\[1\])' "$HERE/setup.sh"
check "results bucket: SSE-S3, TLS-only policy, 7-day expiry; workgroup: SSE_S3 and a scan limit" bash -c "
  grep -q 'put-bucket-encryption' '$HERE/setup.sh' && grep -q 'aws:SecureTransport' '$HERE/setup.sh' &&
  grep -q '\"Days\":7' '$HERE/setup.sh' && grep -q 'EncryptionOption=SSE_S3' '$HERE/setup.sh' && grep -q 'BytesScannedCutoffPerQuery=' '$HERE/setup.sh'"
# shellcheck disable=SC2016  # the pattern is the literal source text
check "results bucket delete passes --expected-bucket-owner" grep -q 'delete-bucket --bucket "$RESULTS_BUCKET" --expected-bucket-owner' "$HERE/teardown.sh"

echo
if [[ "$FAILS" == "0" ]]; then echo "All checks passed."; else echo "$FAILS check(s) failed."; exit 1; fi
