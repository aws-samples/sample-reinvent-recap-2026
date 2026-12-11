#!/usr/bin/env bash
# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
# Offline checks that need neither Docker nor an AWS account.
#   tests/run-tests.sh
# They cover script syntax, the config reader, the Emulator environment file, the exact Docker
# commands (dry run) and the TypeScript helper tests. They do NOT start a real Emulator; that is
# what ./run.sh does.
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SHARED="$HERE/../_shared"
FAILS=0
check() { # check "description" command...
  local d="$1"; shift
  if "$@" >/dev/null 2>&1; then printf 'ok    %s\n' "$d"; else printf 'FAIL  %s\n' "$d"; FAILS=$((FAILS + 1)); fi
}

# 1. every script parses
for f in "$HERE"/*.sh "$HERE"/tests/*.sh "$SHARED"/emulator/*.sh "$SHARED"/lib/*.sh; do
  check "bash -n $(basename "$f")" bash -n "$f"
done

# 2. config reader
TMP="$(mktemp -d)"; trap 'rm -rf "$TMP"' EXIT
cat >"$TMP/c.yaml" <<'YAML'
port: 9400   # comment
region: "eu-west-1"
profile: ''
name_prefix: my-demo
YAML
cfg() { ( source "$SHARED/lib/common.sh"; CONFIG_FILE="$TMP/c.yaml"; cfg_get "$@" ); }
check "cfg_get reads a number and strips a comment" test "$(cfg port 1)" = "9400"
check "cfg_get strips quotes" test "$(cfg region x)" = "eu-west-1"
check "cfg_get returns the default for an empty value" test "$(cfg profile fallback)" = "fallback"
check "cfg_get returns the default for a missing key" test "$(cfg missing dflt)" = "dflt"

# 3. emulator-env.sh sets the documented variables and removes real credentials
envcheck() {
  ( export AWS_ACCESS_KEY_ID=AKIAREAL AWS_PROFILE=prod
    source "$SHARED/emulator/emulator-env.sh" 9300 >/dev/null 2>&1
    [[ "$AWS_ENDPOINT_URL" == "https://127.0.0.1:9300" ]] &&
    [[ "$AWS_CA_BUNDLE" == "$HOME/.aws/emulator/9300/ca.pem" ]] &&
    [[ "$NODE_EXTRA_CA_CERTS" == "$HOME/.aws/emulator/9300/ca.pem" ]] &&
    [[ "$AWS_DISABLE_HOST_PREFIX_INJECTION" == "true" ]] &&
    [[ -z "${AWS_ACCESS_KEY_ID:-}" && -z "${AWS_PROFILE:-}" ]] )
}
check "emulator-env.sh sets the endpoint and removes real credentials" envcheck

# 4. docker commands are what the user guide documents (dry run)
dry="$(EMULATOR_DRY_RUN=1 EMULATOR_MODE=docker "$SHARED/emulator/start-emulator.sh" 9301 2>&1)"
check "dry run builds the image with an architecture argument" grep -q 'docker build --load -t aws-emulator --build-arg EMULATOR_ARCH=' <<<"$dry"
check "dry run publishes the port on 127.0.0.1 only" grep -q -- '-p 127.0.0.1:9301:9301' <<<"$dry"
check "dry run limits memory to 2g" grep -q -- '--memory=2g --memory-swap=2g' <<<"$dry"
check "dry run mounts the state directory" grep -q -- "-v $HOME/.aws/emulator:$HOME/.aws/emulator" <<<"$dry"
check "dry run turns telemetry off" grep -q -- '-p 9301 --telemetry off' <<<"$dry"

# 5. config values are checked before they reach a command or a delete selector
valid() { # valid KEY VALUE cmd... -> writes a one-line config, then runs cmd with the helpers loaded
  printf '%s: %s\n' "$1" "$2" >"$TMP/v.yaml"
  ( source "$SHARED/lib/common.sh"; source "$HERE/lib.sh"; export CONFIG_FILE="$TMP/v.yaml"; "${@:3}" )
}
rejects() { ! valid "$@"; }
check "cfg_prefix accepts the default" valid name_prefix r167-demo cfg_prefix
for bad in "r" "ab" "Prod-Data" "r167;id" "r167'" "r167 demo" "-lead" "$(printf 'a%.0s' {1..40})"; do
  check "cfg_prefix rejects '${bad:0:12}'" rejects name_prefix "$bad" cfg_prefix
done
check "cfg_port accepts 9297" valid port 9297 cfg_port port 9297
for bad in 80 99999 "9297;id" abc "9 297"; do
  check "cfg_port rejects '$bad'" rejects port "$bad" cfg_port port 9297
done
check "cfg_expected_account accepts 123456789012" valid expected_account 123456789012 cfg_expected_account
for bad in 1234 "12345678901x" "123456789012;id"; do
  check "cfg_expected_account rejects '$bad'" rejects expected_account "$bad" cfg_expected_account
done
gn() { ( source "$SHARED/lib/common.sh"; source "$HERE/lib.sh"; generated_names "$@" ); }
check "generated_names keeps the exact generated shape" test "$(gn r167-demo bucket r167-demo-bucket-2612072012abcd)" = "r167-demo-bucket-2612072012abcd"
check "generated_names drops a lookalike" test -z "$(gn r167-demo bucket r167-demo-bucket-prod r167-demo-bucket-2612072012ABCD r167-demo-bucket-2612072012abcde)"

# 6. teardown never deletes in a real account without a yes (stub aws and docker, nothing leaves this machine)
STUB="$TMP/stub"; mkdir -p "$STUB" "$TMP/home"
cat >"$STUB/aws" <<'STUB_AWS'
#!/usr/bin/env bash
echo "$*" >>"$STUB_LOG"
case "$1 $2" in
  "sts get-caller-identity") echo 123456789012 ;;
  "s3api list-buckets") printf 'r167-demo-bucket-2612072012abcd\tr167-demo-bucket-prod\n' ;;
  "dynamodb list-tables") printf 'r167-demo-table-2612072012abcd\tr167-demo-tables-keep\n' ;;
  "sqs list-queues") printf 'https://sqs.us-east-1.amazonaws.com/123456789012/r167-demo-queue-2612072012abcd\thttps://sqs.us-east-1.amazonaws.com/123456789012/r167-demo-queue-orders\n' ;;
  "s3api head-bucket") exit 254 ;;
  "dynamodb describe-table") exit 255 ;;
esac
exit 0
STUB_AWS
printf '#!/usr/bin/env bash\nexit 1\n' >"$STUB/docker"
chmod +x "$STUB/aws" "$STUB/docker"
td() { # td STDIN_TEXT args... -> runs teardown.sh against the stubs, returns with the aws call log in $STUB_LOG
  local input="$1"; shift
  : >"$TMP/aws.log"
  printf '%s' "$input" | env -i HOME="$TMP/home" PATH="$STUB:/usr/bin:/bin:/usr/local/bin" STUB_LOG="$TMP/aws.log" "$HERE/teardown.sh" "$@"
}
deletes() { grep -cE '^(s3 rm|s3api delete-bucket|dynamodb delete-table|sqs delete-queue)' "$TMP/aws.log"; }
td "n
" --all >/dev/null 2>&1
check "teardown --all listed the leftovers before asking" grep -q '^s3api list-buckets' "$TMP/aws.log"
check "teardown --all asks first and an N deletes nothing" test "$(deletes)" = "0"
td "" --all >/dev/null 2>&1
check "teardown --all with no answer (no terminal) deletes nothing" test "$(deletes)" = "0"
td "y
" --all >/dev/null 2>&1
check "teardown --all deletes after a y" test "$(deletes)" = "4"
TD_OUT="$(td "" --all --yes 2>&1)"
check "teardown --all --yes deletes without asking" test "$(deletes)" = "4"
check "teardown --all --yes still prints the account and Region" grep -q 'AWS account 123456789012 .*Region us-east-1' <<<"$TD_OUT"
check "teardown keeps lookalike names it did not create" bash -c "! grep -qE 'bucket-prod|tables-keep|queue-orders' '$TMP/aws.log'"
check "teardown reports the lookalikes as kept" grep -q 'kept: r167-demo-bucket-prod' <<<"$TD_OUT"
td "" --real-aws --yes >/dev/null 2>&1
check "teardown --real-aws --yes uses the same path (4 deletes, no lookalike)" bash -c "[ \"\$(grep -cE '^(s3 rm|s3api delete-bucket|dynamodb delete-table|sqs delete-queue)' '$TMP/aws.log')\" = 4 ] && ! grep -qE 'bucket-prod|tables-keep|queue-orders' '$TMP/aws.log'"
printf 'expected_account: "000000000000"\n' >"$TMP/acct.yaml"
td "" --all --yes --config "$TMP/acct.yaml" >/dev/null 2>&1
check "teardown refuses when expected_account does not match" test "$(deletes)" = "0"
printf 'expected_account: "123456789012"\n' >"$TMP/acct.yaml"
td "" --all --yes --config "$TMP/acct.yaml" >/dev/null 2>&1
check "teardown deletes when expected_account matches" test "$(deletes)" = "4"
td "" --check >/dev/null 2>&1
check "teardown --check deletes nothing" test "$(deletes)" = "0"
: >"$TMP/aws.log"
printf '%s' "" | env -i HOME="$TMP/home" PATH="$STUB:/usr/bin:/bin:/usr/local/bin" STUB_LOG="$TMP/aws.log" \
  AWS_ENDPOINT_URL_S3=https://example.com "$HERE/teardown.sh" --all --yes >/dev/null 2>&1
check "teardown refuses a remote AWS_ENDPOINT_URL_* override and calls AWS not at all" test "$(wc -l <"$TMP/aws.log" | tr -d ' ')" = "0"
printf 'name_prefix: a\n' >"$TMP/bad.yaml"
td "" --all --yes --config "$TMP/bad.yaml" >/dev/null 2>&1
check "teardown refuses a short name_prefix and calls AWS not at all" test "$(wc -l <"$TMP/aws.log" | tr -d ' ')" = "0"

# 7. TypeScript helper tests
if command -v npm >/dev/null 2>&1; then
  check "npm test (helper unit tests)" bash -c "cd '$HERE/app' && { [ -d node_modules ] || npm ci --ignore-scripts --no-audit --no-fund; } && npm test"
else
  printf 'skip  npm test (npm not found)\n'
fi

echo
if [[ "$FAILS" == "0" ]]; then echo "All checks passed."; else echo "$FAILS check(s) failed."; exit 1; fi
