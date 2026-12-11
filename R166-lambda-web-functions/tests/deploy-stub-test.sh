#!/usr/bin/env bash
# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
#
# Runs deploy.sh against a stand-in `aws` command, so no AWS call is made and nothing is created.
# Checks the endpoint limits, the demo token and the input checks. Works on a copy of the demo
# folder, so your own out/ files are left alone.
#   tests/deploy-stub-test.sh
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
WORK="$(mktemp -d)"; trap 'rm -rf "$WORK"' EXIT
FAILS=0
ok()   { printf 'ok    %s\n' "$1"; }
fail() { printf 'FAIL  %s\n' "$1"; FAILS=$((FAILS + 1)); }

mkdir -p "$WORK/R166-lambda-web-functions" "$WORK/bin"
for item in deploy.sh app; do cp -R "$HERE/$item" "$WORK/R166-lambda-web-functions/$item"; done
ln -s "$HERE/../_shared" "$WORK/_shared"
DEMO="$WORK/R166-lambda-web-functions"

cat >"$WORK/bin/aws" <<'STUB'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"$STUB_LOG"
case "$1 $2" in
  "sts get-caller-identity") printf '123456789012\tarn:aws:iam::123456789012:user/test\n' ;;
  "lambda-web get-web-function-endpoint") printf 'abc123.lambda-web.us-east-1.on.aws\n' ;;
esac
exit 0
STUB
chmod +x "$WORK/bin/aws"
export STUB_LOG="$WORK/aws-calls.log" PATH="$WORK/bin:$PATH"

run_deploy() { : >"$STUB_LOG"; bash "$DEMO/deploy.sh" --yes --config "$1" >"$WORK/out.txt" 2>&1; }

# 1. Defaults
printf 'region: us-east-1\n' >"$WORK/default.yaml"
if run_deploy "$WORK/default.yaml"; then ok "deploy.sh finishes against the stand-in aws"; else fail "deploy.sh finishes against the stand-in aws"; cat "$WORK/out.txt"; fi
CALL="$(grep '^lambda-web deploy' "$STUB_LOG" || true)"
grep -q -- '--max-environments 20' <<<"$CALL" && ok "endpoint is capped at 20 environments" || fail "endpoint is capped at 20 environments"
grep -q -- '--rate-limit 500' <<<"$CALL" && ok "endpoint is capped at 500 requests per second" || fail "endpoint is capped at 500 requests per second"
grep -qE -- '--env R166_CPU_TOKEN=[0-9a-f]{32}( |$)' <<<"$CALL" && ok "a 32-character hex token is passed as R166_CPU_TOKEN" || fail "a 32-character hex token is passed as R166_CPU_TOKEN"
grep -q -- '--auth-type ApplicationManaged' <<<"$CALL" && ok "default auth type is ApplicationManaged" || fail "default auth type is ApplicationManaged"
grep -qE '#token=[0-9a-f]{32}$' "$DEMO/out/dashboard-url.txt" && ok "dashboard-url.txt carries the token in the fragment" || fail "dashboard-url.txt carries the token in the fragment"
! grep -q 'token' "$DEMO/out/url.txt" && ok "url.txt carries no token" || fail "url.txt carries no token"
TOKEN_ARG="$(grep -oE 'R166_CPU_TOKEN=[0-9a-f]{32}' <<<"$CALL" | head -n 1)"
grep -q "${TOKEN_ARG#*=}" "$WORK/out.txt" && ok "the token printed matches the token deployed" || fail "the token printed matches the token deployed"

# 2. A second deploy gets a different token
FIRST="$TOKEN_ARG"; run_deploy "$WORK/default.yaml"
SECOND="$(grep -oE 'R166_CPU_TOKEN=[0-9a-f]{32}' "$STUB_LOG" | head -n 1)"
[[ -n "$SECOND" && "$FIRST" != "$SECOND" ]] && ok "every deploy generates a new token" || fail "every deploy generates a new token"

# 3. Overrides reach the CLI
printf 'max_environments: 4\nrate_limit: 100\nauth_type: IamAuth\n' >"$WORK/override.yaml"
run_deploy "$WORK/override.yaml"
CALL="$(grep '^lambda-web deploy' "$STUB_LOG" || true)"
grep -q -- '--max-environments 4 --rate-limit 100' <<<"$CALL" && grep -q -- '--auth-type IamAuth' <<<"$CALL" \
  && ok "config values reach the deploy call" || fail "config values reach the deploy call"

# 4. Bad values are refused before any deploy call
for bad in 'function_name: x;id' 'function_name: $(id)' 'endpoint_name: dev;id' 'auth_type: None' 'rate_limit: 5;rm' 'timeout_seconds: abc' 'region: us-east-1;id'; do
  printf '%s\n' "$bad" >"$WORK/bad.yaml"
  if run_deploy "$WORK/bad.yaml"; then fail "refuses: $bad"
  elif grep -q '^lambda-web deploy' "$STUB_LOG"; then fail "refuses before deploying: $bad"
  else ok "refuses: $bad"; fi
done

echo
if [[ "$FAILS" == "0" ]]; then echo "deploy.sh checks passed."; else echo "$FAILS deploy.sh check(s) failed."; exit 1; fi
