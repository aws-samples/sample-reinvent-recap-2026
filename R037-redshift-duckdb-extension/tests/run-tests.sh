#!/usr/bin/env bash
# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
# Offline checks: no Docker, no AWS account, no DuckDB.
#   tests/run-tests.sh
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
FAILS=0
check() { local d="$1"; shift; if "$@" >/dev/null 2>&1; then printf 'ok    %s\n' "$d"; else printf 'FAIL  %s\n' "$d"; FAILS=$((FAILS + 1)); fi; }

for f in "$HERE"/*.sh "$HERE"/tests/*.sh; do check "bash -n $(basename "$f")" bash -n "$f"; done
check "python helpers compile" python3 -m py_compile "$HERE/run_sql.py" "$HERE/verify_compare.py"
check "unit tests: statement splitting, placeholders, ATTACH shape, Data API parsing" python3 "$HERE/tests/test_helpers.py"

cidr_check() {
  ( HERE="$HERE"; CONFIG_FILE=/dev/null; source "$HERE/lib.sh"
    cidr_ok 203.0.113.10/32 && cidr_ok 10.0.0.0/24 && ! cidr_ok 0.0.0.0/0 && ! cidr_ok ::/0 && ! cidr_ok "" && ! cidr_ok 10.0.0.0/8 && ! cidr_ok 1.2.3.4 \
      && ! cidr_ok 0.0.0.0/24 && ! cidr_ok abc/32 && ! cidr_ok 1.2.3.4/99 && ! cidr_ok 256.1.1.1/32 && ! cidr_ok 10.0.0.0/23 \
      && ! cidr_ok ::1/128 && ! cidr_ok "1.2.3.4/32 " )
}
check "setup refuses to open port 5439 wider than a /24" cidr_check

stmt_check() {
  ( HERE="$HERE"; CONFIG_FILE=/dev/null; source "$HERE/lib.sh"
    n=0; count() { n=$((n + 1)); }
    each_statement "$HERE/sql/seed.sql" count
    [[ "$n" == "3" ]] )
}
check "seed.sql splits into 3 Data API statements (one statement per call)" stmt_check

defaults_check() {
  ( HERE="$HERE"; CONFIG_FILE="$HERE/config.example.yaml"; source "$HERE/lib.sh"; unset PROFILE REGION EMULATOR_PORT; load_config
    [[ "$REGION" == "us-east-1" && "$WG" == "r037-wg" && "$NS" == "r037-ns" && "$BASE_RPU" == "4" && "$EMULATOR_PORT" == "9297" ]] )
}
check "config.example.yaml defaults load (us-east-1, r037-wg, 4 RPU, port 9297)" defaults_check

check "setup.sh tags resources demo=reinvent-2026-recap" grep -q 'DEMO_TAG' "$HERE/setup.sh"
check "real-AWS scripts call leave_emulator_env (via use_real)" grep -q 'leave_emulator_env' "$HERE/lib.sh"
check "run.sh without a mode prints help and exits non-zero" bash -c "! bash '$HERE/run.sh' >/dev/null 2>&1"
check "setup.sh without a mode prints help and exits non-zero" bash -c "! bash '$HERE/setup.sh' >/dev/null 2>&1"

# Ownership guard: a stub `aws` stands in for AWS, so these checks create and delete nothing real.
# The stub reports one workgroup and one namespace, answers list-tags-for-resource from $STUB_TAG, and logs every call.
STUB_DIR="$(mktemp -d "${TMPDIR:-/tmp}/r037-stub.XXXXXX")"
trap 'rm -rf "$STUB_DIR"' EXIT
mkdir -p "$STUB_DIR/bin"
cat >"$STUB_DIR/bin/aws" <<'STUB'
#!/usr/bin/env bash
echo "$*" >>"$STUB_DIR/calls.log"
case "$*" in
  *"sts get-caller-identity"*) echo 123456789012 ;;
  *"list-workgroups"*) [[ -e "$STUB_DIR/wg-deleted" ]] || echo r037-wg ;;
  *"list-namespaces"*) [[ -e "$STUB_DIR/ns-deleted" ]] || echo r037-ns ;;
  *"get-workgroup"*) echo "arn:aws:redshift-serverless:us-east-1:123456789012:workgroup/stub" ;;
  *"get-namespace"*) echo "arn:aws:redshift-serverless:us-east-1:123456789012:namespace/stub" ;;
  *"list-tags-for-resource"*) [[ -n "${STUB_TAG_FAIL:-}" ]] && exit 254; echo "${STUB_TAG:-None}" ;;
  *"describe-security-groups --group-ids"*) printf '%s\n' "${STUB_SG:-}" ;;
  *"delete-workgroup"*) touch "$STUB_DIR/wg-deleted" ;;
  *"delete-namespace"*) touch "$STUB_DIR/ns-deleted" ;;
esac
STUB
chmod +x "$STUB_DIR/bin/aws"
printf 'out_dir: %s/out\n' "$STUB_DIR" >"$STUB_DIR/config.yaml"

# stub_run TAG SCRIPT [ARGS...] -> runs a demo script against the stub with a clean call log
stub_run() {
  local tag="$1" script="$2"; shift 2
  rm -f "$STUB_DIR/calls.log" "$STUB_DIR/wg-deleted" "$STUB_DIR/ns-deleted"
  STUB_DIR="$STUB_DIR" STUB_TAG="$tag" PATH="$STUB_DIR/bin:$PATH" R037_CACHE_ROOT="$STUB_DIR/cache" \
    bash "$HERE/$script" "$@" --config "$STUB_DIR/config.yaml" >"$STUB_DIR/out.log" 2>&1
}
never_called() { ! grep -qE "$1" "$STUB_DIR/calls.log" 2>/dev/null; }

tag_check() {
  ( HERE="$HERE"; CONFIG_FILE=/dev/null; source "$HERE/lib.sh"; REGION=us-east-1
    export STUB_DIR PATH="$STUB_DIR/bin:$PATH"
    STUB_TAG="$DEMO_TAG" has_demo_tag arn:x && ! STUB_TAG=None has_demo_tag arn:x && ! STUB_TAG=someone-else has_demo_tag arn:x \
      && ! STUB_TAG_FAIL=1 has_demo_tag arn:x && ! has_demo_tag "" )
}
check "has_demo_tag accepts only demo=reinvent-2026-recap and fails closed" tag_check

teardown_untagged() { ! stub_run "" teardown.sh --real-aws --yes && never_called 'delete-(workgroup|namespace|security-group)' && grep -q 'not tagged' "$STUB_DIR/out.log"; }
check "teardown refuses to delete a workgroup that is not tagged demo=..." teardown_untagged

teardown_tag_unreadable() { ! STUB_TAG_FAIL=1 stub_run "" teardown.sh --real-aws --yes && never_called 'delete-(workgroup|namespace|security-group)'; }
check "teardown refuses when the tags cannot be read" teardown_tag_unreadable

teardown_tagged() { stub_run "reinvent-2026-recap" teardown.sh --real-aws --yes && grep -q 'delete-workgroup' "$STUB_DIR/calls.log" && grep -q 'delete-namespace' "$STUB_DIR/calls.log"; }
check "teardown deletes a workgroup and namespace that carry demo=..." teardown_tagged

teardown_asks() { ! stub_run "reinvent-2026-recap" teardown.sh --real-aws </dev/null && never_called 'delete-' && grep -q 'Nothing was changed' "$STUB_DIR/out.log"; }
check "real teardown deletes nothing without an answer" teardown_asks

teardown_all_asks() { stub_run "reinvent-2026-recap" teardown.sh --all </dev/null; never_called 'delete-'; }
check "teardown --all deletes nothing without an answer or --yes" teardown_all_asks

setup_untagged() { ! stub_run "" setup.sh --real-aws && never_called 'create-|execute-statement|authorize-' && grep -q 'not tagged' "$STUB_DIR/out.log"; }
check "setup refuses to reuse (and re-seed) a workgroup that is not tagged demo=..." setup_untagged

setup_asks() { ! stub_run "reinvent-2026-recap" setup.sh --real-aws </dev/null && never_called 'create-|execute-statement|authorize-' && grep -q 'Nothing was changed' "$STUB_DIR/out.log"; }
check "setup changes nothing without an answer" setup_asks

# run.sh needs the venv; a stub python that says duckdb imports keeps this offline (nothing is installed).
mkdir -p "$STUB_DIR/cache/r037-venv/bin"
printf '#!/usr/bin/env bash\necho "python $*" >>"$STUB_DIR/calls.log"\n' >"$STUB_DIR/cache/r037-venv/bin/python"
chmod +x "$STUB_DIR/cache/r037-venv/bin/python"
run_untagged() { ! stub_run "" run.sh --real-aws && ! grep -q 'run_sql.py' "$STUB_DIR/calls.log" && grep -q 'not tagged' "$STUB_DIR/out.log"; }
check "run.sh refuses to attach to a workgroup that is not tagged demo=..." run_untagged

rm_guard() {
  ( HERE="$HERE"; CONFIG_FILE=/dev/null; R037_CACHE_ROOT="$STUB_DIR/cache"; source "$HERE/lib.sh"
    mkdir -p "$STUB_DIR/elsewhere" "$STUB_DIR/cache/r037-junk" "$STUB_DIR/cache/other"
    ! rm_owned "$STUB_DIR/elsewhere" && [[ -d "$STUB_DIR/elsewhere" ]] \
      && ! rm_owned "$STUB_DIR/cache/other" && [[ -d "$STUB_DIR/cache/other" ]] \
      && ! rm_owned "$STUB_DIR/cache/r037-junk/../other" && [[ -d "$STUB_DIR/cache/other" ]] \
      && rm_owned "$STUB_DIR/cache/r037-junk" && [[ ! -e "$STUB_DIR/cache/r037-junk" ]] )
}
check "teardown deletes only \$CACHE_ROOT/*r037* or out/, never a folder named by R037_VENV elsewhere" rm_guard

generic_env() {
  ( HERE="$HERE"; CONFIG_FILE=/dev/null; source "$HERE/lib.sh"; PROFILE=someone REGION=eu-west-1; load_config
    [[ "$REGION" == us-east-1 && -z "$PROFILE" ]] )
}
check "an exported PROFILE or REGION does not retarget the demo" generic_env

bad_cfg() {
  printf '%s\n' "$1" >"$STUB_DIR/bad.yaml"
  ! ( HERE="$HERE"; CONFIG_FILE="$STUB_DIR/bad.yaml"; source "$HERE/lib.sh"; load_config ) 2>/dev/null
}
cfg_check() { bad_cfg "name_prefix: \"r'x\"" && bad_cfg "region: \"us-east-1'\"" && bad_cfg "database: \"dev;x\"" && bad_cfg "base_rpu: 2" && bad_cfg "profile: \"a'b\""; }
check "config values that would break SQL or CLI calls are refused" cfg_check

sg_check() {
  ( HERE="$HERE"; CONFIG_FILE=/dev/null; source "$HERE/lib.sh"; load_config; export STUB_DIR PATH="$STUB_DIR/bin:$PATH"
    STUB_SG=$'1\ttcp\t5439\t5439\t1\t203.0.113.10/32\t0\t0' sg_rules_ok sg-1 203.0.113.10/32 \
      && ! STUB_SG=$'1\ttcp\t5439\t5439\t1\t198.51.100.7/32\t0\t0' sg_rules_ok sg-1 203.0.113.10/32 \
      && ! STUB_SG=$'2\ttcp\t5439\t5439\t1\t203.0.113.10/32\t0\t0' sg_rules_ok sg-1 203.0.113.10/32 \
      && ! STUB_SG=$'1\ttcp\t5439\t5439\t2\t203.0.113.10/32\t0\t0' sg_rules_ok sg-1 203.0.113.10/32 \
      && ! STUB_SG="" sg_rules_ok sg-1 203.0.113.10/32 )
}
check "a reused security group must hold exactly TCP 5439 from this CIDR" sg_check

echo
if [[ "$FAILS" == "0" ]]; then echo "All checks passed."; else echo "$FAILS check(s) failed."; exit 1; fi
