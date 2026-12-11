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

sql_check() {
  ( CONFIG_FILE=/dev/null; source "$HERE/lib.sh"
    q="$(compare_sql)"; c="$(ctas_sql my-bucket)"
    case "$q" in *"FROM r035_demo.events"*"GROUP BY country"*) ;; *) exit 1 ;; esac
    case "$q" in *percentile*|*quantile*) exit 1 ;; esac          # not portable between the engines
    case "$c" in *"s3://my-bucket/data/events/"*"sequence(1, 5000)"*) ;; *) exit 1 ;; esac )
}
check "compare query is portable and CTAS targets the bucket (20 million rows = 4000 x 5000)" sql_check
check "run.sh without a mode prints help and exits non-zero" bash -c "! bash '$HERE/run.sh' >/dev/null 2>&1"
check "run.sh -h exits zero" bash "$HERE/run.sh" -h
check "engine override uses the documented CLI flag" grep -q -- '--engine-version' "$HERE/lib.sh"
check "engine values are the ListEngineVersions strings" grep -q 'SelectedEngineVersion=Athena engine version 3' "$HERE/run.sh"
check "attach script uses the documented extension statements" grep -q "TYPE athena" "$HERE/duckdb_attach.sql"
check "no file is uploaded from this machine" bash -c "! grep -E 's3 (sync|cp)|put-object' '$HERE'/*.sh"

# ---- ownership: teardown removes only what carries demo=reinvent-2026-recap; run.sh refuses names it does not own.
# A fake `aws` on PATH answers every call and logs it, so nothing here reaches a real account. It exits 1 on any
# call it does not know. FAKE_TAGGED=1 makes every resource look created by the demo, 0 makes it somebody else's.
FAKE="$(mktemp -d "${TMPDIR:-/tmp}/r035-fake.XXXXXX")"
trap 'rm -rf "$FAKE"' EXIT
mkdir -p "$FAKE/bin" "$FAKE/demo/tests" "$FAKE/_shared/lib"
cp "$HERE"/lib.sh "$HERE"/run.sh "$HERE"/teardown.sh "$FAKE/demo/"
cp "$HERE/../_shared/lib/common.sh" "$FAKE/_shared/lib/"
cat > "$FAKE/bin/aws" <<'FAKEAWS'
#!/usr/bin/env bash
echo "$*" >> "$FAKE_LOG"
tagged="${FAKE_TAGGED:-0}"; count=0; [[ "$tagged" == 1 ]] && count=1
case "$1 $2" in
  "sts get-caller-identity") echo 123456789012 ;;
  "athena get-work-group"|"athena delete-work-group"|"athena start-query-execution"*) [[ "$3" == help ]] && echo "--engine-version"; echo '{}' ;;
  "athena list-tags-for-resource") echo "$count" ;;
  "athena list-work-groups") echo "r035-v3" ;;
  "glue get-database") if [[ "$*" == *Parameters* ]]; then [[ "$tagged" == 1 ]] && echo reinvent-2026-recap || echo None; else echo '{}'; fi ;;
  "glue get-table") if [[ "$tagged" == 1 ]]; then echo "s3://r035-athena-duckdb-123456789012/data/events/"; else echo "s3://somebody-else/data/events/"; fi ;;
  "glue get-tables") echo 0 ;;
  "glue delete-table"|"glue delete-database") ;;
  "s3api head-bucket") ;;
  "s3api get-bucket-tagging") echo "$count" ;;
  "s3 rb") ;;
  *) echo "fake aws: unexpected call: $*" >&2; exit 1 ;;
esac
FAKEAWS
chmod +x "$FAKE/bin/aws"
export FAKE_LOG="$FAKE/calls.log"

# fake_run TAGGED SCRIPT ARGS... -> runs the copied script with the fake aws; the call log is left in $FAKE_LOG
fake_run() {
  local tagged="$1"; shift
  : > "$FAKE_LOG"; mkdir -p "$FAKE/demo/out"
  ( cd "$FAKE/demo" && PATH="$FAKE/bin:$PATH" FAKE_TAGGED="$tagged" TD_WAIT=0 CONFIG_FILE=/dev/null "$@" ) >"$FAKE/out.log" 2>&1
}
deleted()      { grep -Eq 'delete-work-group|glue delete-|s3 rb' "$FAKE_LOG"; }
wrote()        { grep -Eq ' (create|put|delete)-|--query-string' "$FAKE_LOG"; }
tagged_td()    { fake_run 1 ./teardown.sh --yes; grep -q 'delete-work-group' "$FAKE_LOG" && grep -q 'glue delete-table' "$FAKE_LOG" \
                   && grep -q 'glue delete-database' "$FAKE_LOG" && grep -q 's3 rb' "$FAKE_LOG" && [[ ! -e "$FAKE/demo/out" ]]; }
untagged_td()  { fake_run 0 ./teardown.sh --yes; ! deleted && grep -q 'did not create it' "$FAKE/out.log"; }
untagged_all() { fake_run 0 ./teardown.sh --all --yes; ! deleted; }
check_only()   { fake_run 1 ./teardown.sh --check; ! deleted; }
run_refuses()  { ! fake_run 0 ./run.sh --real-aws && ! wrote && grep -q 'was not created by this demo' "$FAKE/out.log"; }
td_asks()      { ! fake_run 1 ./teardown.sh </dev/null && ! deleted && grep -q 'Nothing was changed' "$FAKE/out.log"; }
td_all_asks()  { fake_run 1 ./teardown.sh --all </dev/null; ! deleted; }
td_no()        { ! fake_run 1 ./teardown.sh <<<"n" && ! deleted; }
run_asks()     { ! fake_run 1 ./run.sh --real-aws </dev/null && ! wrote && grep -q 'Nothing was changed' "$FAKE/out.log"; }
# a[$(cmd)] in an arithmetic context runs cmd; every value that reaches arithmetic must be refused first.
bad_value()    { local f="$FAKE/bad.yaml"; printf '%s\n' "$1" > "$f"; rm -f "$FAKE/pwned"
                 ! ( cd "$FAKE/demo" && PATH="$FAKE/bin:$PATH" CONFIG_FILE="$f" ./run.sh --real-aws --yes ${2:+--runs "$2"} ) >/dev/null 2>&1 \
                   && [[ ! -e "$FAKE/pwned" ]]; }
bad_rows()     { bad_value "rows_millions: a[\$(touch $FAKE/pwned)]"; }
big_rows()     { bad_value "rows_millions: 41"; }
bad_prefix()   { bad_value "name_prefix: r035-x"; }
bad_runs()     { bad_value "region: us-east-1" "a[\$(touch $FAKE/pwned)]"; }
bad_bucket()   { ( CONFIG_FILE="$FAKE/bb.yaml"; printf 'bucket_name: "x;y"\n' > "$CONFIG_FILE"; source "$HERE/lib.sh"; bucket_name ) && return 1; return 0; }
check "real teardown deletes nothing without an answer" td_asks
check "teardown --all deletes nothing without an answer or --yes" td_all_asks
check "real teardown deletes nothing when the answer is n" td_no
check "run.sh --real-aws creates nothing without an answer" run_asks
check "rows_millions with an arithmetic payload is refused and never runs" bad_rows
check "rows_millions above 40 is refused" big_rows
check "name_prefix with a hyphen is refused" bad_prefix
check "--runs with an arithmetic payload is refused and never runs" bad_runs
check "an invalid bucket_name is refused" bad_bucket
no_override()  { ( export R035_OUT=/tmp/elsewhere; CONFIG_FILE=/dev/null; HERE="$FAKE/demo"; source "$HERE/lib.sh"; [[ "$OUT_DIR" == "$FAKE/demo/out" ]] ); }
check "teardown deletes the resources that carry the demo tag" tagged_td
check "teardown leaves workgroups, table, database and bucket without the tag alone" untagged_td
check "teardown --all also leaves untagged resources alone" untagged_all
check "teardown --check deletes nothing" check_only
check "run.sh refuses an existing workgroup that is not the demo's, before it writes anything" run_refuses
check "the results folder cannot be redirected by an environment variable" no_override
check "run.sh tags the bucket it creates" grep -q 'put-bucket-tagging' "$HERE/run.sh"
check "run.sh tags the Glue database" grep -q "DBPROPERTIES" "$HERE/run.sh"
check "no account id is written in the demo folder" bash -c "! grep -rnE '(^|[^0-9A-Za-z])[0-9]{12}([^0-9A-Za-z]|\$)' '$HERE' --include='*' --exclude-dir=out | grep -v 123456789012"

echo
if [[ "$FAILS" == "0" ]]; then echo "All checks passed."; else echo "$FAILS check(s) failed."; exit 1; fi
