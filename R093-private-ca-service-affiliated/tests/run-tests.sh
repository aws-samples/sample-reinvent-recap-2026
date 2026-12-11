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
check "run.sh -h prints help" bash "$HERE/run.sh" -h
check "real-aws.sh -h prints the cost warning" bash -c "bash '$HERE/real-aws.sh' -h | grep -q 'COST'"

check "CA configuration is valid JSON with the key and signing algorithm" bash -c "
  HERE='$HERE'; CONFIG_FILE=/dev/null; source '$HERE/lib.sh'
  ca_config demo | python3 -c 'import json,sys; c=json.load(sys.stdin); assert c[\"KeyAlgorithm\"]==\"RSA_2048\" and c[\"SigningAlgorithm\"]==\"SHA256WITHRSA\" and c[\"Subject\"][\"CommonName\"]==\"demo\"'"
check "signing algorithm follows the EC key" bash -c "
  HERE='$HERE'; CONFIG_FILE=/dev/null; source '$HERE/lib.sh'; [ \"\$(signing_algorithm_for EC_secp384r1)\" = SHA384WITHECDSA ]"
check "config defaults: documented affiliation code" bash -c "
  HERE='$HERE'; CONFIG_FILE=/dev/null; source '$HERE/lib.sh'; [ \"\$AFFILIATION_CODE\" = IAM_WORKLOAD_IDENTITY ]"
check "config values override defaults" bash -c "
  t=\$(mktemp); printf 'name_prefix: abc\nservice_affiliation_code: \"X_Y\"  # c\n' >\$t
  HERE='$HERE'; CONFIG_FILE=\$t; source '$HERE/lib.sh'; [ \"\$NAME_PREFIX\" = abc ] && [ \"\$AFFILIATION_CODE\" = X_Y ]"

# Teardown ownership guard, against a stub `aws` that records every call (no AWS account, no Emulator).
STUB="$(mktemp -d "${TMPDIR:-/tmp}/r093-stub.XXXXXX")"
trap 'rm -rf "$STUB"' EXIT
cat >"$STUB/aws" <<'STUBEOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"$STUB_LOG"
case "$*" in
  *list-certificate-authorities*) [[ "${STUB_LIST_FAILS:-0}" == 1 ]] && exit 254; printf 'arn:ours\tarn:theirs\n' ;;
  *"list-tags"*arn:ours*) echo demo ;;
  *"list-tags"*arn:theirs*) echo None ;;
  *describe-certificate-authority*) echo ACTIVE ;;
  *) : ;;
esac
STUBEOF
chmod +x "$STUB/aws"
export STUB_LOG="$STUB/calls.log"
# lib_run FUNCTION... -> runs a lib.sh function in a fresh shell with the stub CLI first on PATH.
lib_run() { PATH="$STUB:$PATH" CONFIG_FILE=/dev/null HERE="$HERE" bash -c 'source "$HERE/lib.sh"; "$@"' _ "$@"; }

t_real_selects_tagged_only() { : >"$STUB_LOG"; [[ "$(lib_run live_cas_with_prefix 2>/dev/null)" == arn:ours ]]; }
t_emulator_selects_all() {
  local out; : >"$STUB_LOG"
  out="$(EMULATOR_ACTIVE_PORT=9297 AWS_ENDPOINT_URL=https://127.0.0.1:9297 lib_run live_cas_with_prefix 2>/dev/null | tr '\n' ' ')"
  [[ "$out" == 'arn:ours arn:theirs ' ]] && ! grep -q list-tags "$STUB_LOG"
}
t_flag_alone_keeps_tag_check() {
  : >"$STUB_LOG"
  [[ "$(EMULATOR_ACTIVE_PORT=9297 AWS_ENDPOINT_URL='' lib_run live_cas_with_prefix 2>/dev/null)" == arn:ours ]] && grep -q list-tags "$STUB_LOG"
}
t_enter_emulator_env_clears_overrides() {
  local h rc=0; h="$(mktemp -d "${TMPDIR:-/tmp}/r093-home.XXXXXX")"
  HOME="$h" AWS_ENDPOINT_URL_ACM_PCA=https://acm-pca.example AWS_IGNORE_CONFIGURED_ENDPOINT_URLS=true \
    CONFIG_FILE=/dev/null HERE="$HERE" bash -c 'source "$HERE/lib.sh"; enter_emulator_env 9297 2>/dev/null
      [[ -z "${AWS_ENDPOINT_URL_ACM_PCA+x}" && -z "${AWS_IGNORE_CONFIGURED_ENDPOINT_URLS+x}" && "$AWS_ENDPOINT_URL" == https://127.0.0.1:9297 ]]' || rc=$?
  rm -rf "$h"; [[ "$rc" == 0 ]]
}
t_failed_list_deletes_nothing() {
  local rc=0; : >"$STUB_LOG"
  STUB_LIST_FAILS=1 lib_run delete_all_prefixed >/dev/null 2>&1 || rc=$?
  [[ "$rc" != 0 ]] && ! grep -q 'delete-certificate-authority ' "$STUB_LOG"
}
t_delete_skips_untagged() {
  : >"$STUB_LOG"; lib_run delete_all_prefixed >/dev/null 2>&1
  grep -q 'delete-certificate-authority .*arn:ours' "$STUB_LOG" && ! grep -q 'delete-certificate-authority .*arn:theirs' "$STUB_LOG"
}
# value_rejected KEY VALUE -> lib.sh refuses to load with KEY: VALUE in the config
value_rejected() {
  local t rc=0; t="$(mktemp "${TMPDIR:-/tmp}/r093-cfg.XXXXXX")"; printf '%s: %s\n' "$1" "$2" >"$t"
  CONFIG_FILE="$t" HERE="$HERE" bash -c 'source "$HERE/lib.sh"' >/dev/null 2>&1 || rc=$?
  rm -f "$t"; [[ "$rc" != 0 ]]
}
prefix_rejected() { value_rejected name_prefix "$1"; }
t_all_needs_yes() {
  local rc=0; : >"$STUB_LOG"
  PATH="$STUB:$PATH" bash "$HERE/teardown.sh" --all </dev/null >/dev/null 2>&1 || rc=$?
  [[ "$rc" != 0 && ! -s "$STUB_LOG" ]]
}
check "real AWS: only the CA carrying the demo tag is selected" t_real_selects_tagged_only
check "Emulator: every prefixed CA is selected, no tag lookup" t_emulator_selects_all
check "EMULATOR_ACTIVE_PORT without the local endpoint keeps the tag check" t_flag_alone_keeps_tag_check
check "enter_emulator_env drops service-specific endpoint overrides" t_enter_emulator_env_clears_overrides
check "a failed list is an error, and nothing is deleted" t_failed_list_deletes_nothing
check "real AWS: delete_all_prefixed never deletes the untagged CA" t_delete_skips_untagged
for bad in 'r093;id' "a'b" 'R093' '-abc' 'ab' 'abc-' 'a b' '$(id)'; do
  check "name_prefix '$bad' is rejected" prefix_rejected "$bad"
done
check "key_algorithm with a quote is rejected" value_rejected key_algorithm 'RSA_2048","X":"y'
check "unknown key_algorithm is rejected" value_rejected key_algorithm SM2
check "region with a space is rejected" value_rejected region 'us-east-1 --endpoint-url'
check "region not shaped like a Region is rejected" value_rejected region USEAST1
check "deletion_days 6 is rejected" value_rejected deletion_days 6
check "deletion_days 31 is rejected" value_rejected deletion_days 31
check "service_affiliation_code with a comma is rejected" value_rejected service_affiliation_code 'IAM_WORKLOAD_IDENTITY,X=y'
check "signing algorithm for EC_secp521r1 is SHA512WITHECDSA" bash -c "
  HERE='$HERE'; CONFIG_FILE=/dev/null; source '$HERE/lib.sh'; [ \"\$(signing_algorithm_for EC_secp521r1)\" = SHA512WITHECDSA ]"
check "deletion_days 30 and EC_secp521r1 are accepted" bash -c "
  t=\$(mktemp); printf 'deletion_days: 30\nkey_algorithm: EC_secp521r1\n' >\$t
  HERE='$HERE'; CONFIG_FILE=\$t; source '$HERE/lib.sh'; rm -f \$t; [ \"\$DELETE_DAYS\" = 30 ]"
check "teardown.sh --all without --yes refuses and makes no AWS call" t_all_needs_yes

# Request shapes: every flag the scripts use exists in the AWS CLI model (skipped if the CLI is too old).
if aws acm-pca create-certificate-authority-association help >/dev/null 2>&1; then
  check "create-certificate-authority has --usage-mode and --service-affiliation" bash -c "aws acm-pca create-certificate-authority help | grep -q -e '--usage-mode' && aws acm-pca create-certificate-authority help | grep -q -e '--service-affiliation'"
  for c in create delete; do
    check "$c-certificate-authority-association takes the ARN flags" bash -c "aws acm-pca $c-certificate-authority-association help | grep -q -e '--associated-resource-arn' && aws acm-pca $c-certificate-authority-association help | grep -q -e '--certificate-authority-arn'"
  done
  check "list-certificate-authority-associations exists" bash -c "aws acm-pca list-certificate-authority-associations help | grep -q -e '--certificate-authority-arn'"
  check "service-affiliation shorthand parses" aws acm-pca create-certificate-authority --service-affiliation ServiceAffiliationCode=IAM_WORKLOAD_IDENTITY --generate-cli-skeleton input
else
  printf 'skip  AWS CLI is too old for the service-affiliated commands (need 2.43 or later)\n'
fi

# Safety: the real-AWS script asks first, leaves the Emulator environment and deletes in an EXIT trap.
check "real-aws.sh asks for confirmation" grep -q 'Type "create real CAs"' "$HERE/real-aws.sh"
check "real-aws.sh calls leave_emulator_env before any AWS call" bash -c "grep -n 'leave_emulator_env\|get-caller-identity' '$HERE/real-aws.sh' | head -1 | grep -q leave_emulator_env"
check "real-aws.sh deletes in an EXIT trap" grep -q "^trap .*EXIT" "$HERE/real-aws.sh"
check "real-aws.sh tries the association only with --try-association" bash -c "grep -q 'TRY_ASSOC\" != \"1\"' '$HERE/real-aws.sh' && bash '$HERE/real-aws.sh' -h | grep -q -e '--try-association'"
check "teardown.sh signals a pid only if it is aws-emulator" grep -q "grep -q 'aws-emulator'" "$HERE/teardown.sh"
check "run.sh refuses an unknown option" bash -c "! bash '$HERE/run.sh' --bogus"

echo
if [[ "$FAILS" == "0" ]]; then echo "All checks passed."; else echo "$FAILS check(s) failed."; exit 1; fi
