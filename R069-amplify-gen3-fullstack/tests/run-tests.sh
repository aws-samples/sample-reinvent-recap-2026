#!/usr/bin/env bash
# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
# Offline checks for R069. No Docker, no AWS account, no network.
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=../../_shared/lib/common.sh
source "$HERE/../_shared/lib/common.sh"
fail() { printf '\033[1;31mFAIL\033[0m %s\n' "$*"; exit 1; }

# 1. Shell syntax
for f in run.sh teardown.sh emulator-probe.sh scripts/env.sh scripts/two-users.sh tests/run-tests.sh; do
  bash -n "$HERE/$f" || fail "bash -n $f"
done
ok "bash -n on every script"

# 2. No bash 4+ features (macOS ships bash 3.2)
if grep -n -E 'declare -A|mapfile|readarray|wait -n|\$\{[a-zA-Z_]+,,\}|\$\{[a-zA-Z_]+\^\^\}' \
     "$HERE"/*.sh "$HERE"/scripts/*.sh >/dev/null; then fail "bash 4+ feature found"; fi
ok "bash 3.2 compatible"

# 3. JavaScript syntax
require_cmd node
for f in app/server.js app/build.js; do node --check "$HERE/$f" || fail "node --check $f"; done
ok "node --check app/*.js"

# 4. amplify.jsonc: valid JSON (no comments are used), the fields the CLI reads, no trailing commas
require_cmd jq
jq -e '.name == "r069-notes" and .backend.auth.emailAndPassword.enabled == true and .deploy.output_directory == "dist"' \
  "$HERE/amplify.jsonc" >/dev/null || fail "amplify.jsonc shape"
ok "amplify.jsonc has name, backend.auth.emailAndPassword and deploy.output_directory"

# 5. Migration: RLS on, a grant to authenticated only, one owner-pinned policy per operation, no bypasses
M="$(cat "$HERE"/migrations/*.sql | tr 'A-Z' 'a-z')"
grep -q 'alter table public.notes enable row level security' <<<"$M" || fail "RLS not enabled"
grep -q 'grant select, insert, update, delete on public.notes to authenticated' <<<"$M" || fail "grant missing"
for op in select insert update delete; do
  grep -q "for $op to authenticated" <<<"$M" || fail "no $op policy"
done
[[ "$(grep -o '(select auth.uid())' <<<"$M" | wc -l | tr -d ' ')" -ge 5 ]] || fail "policies must pin owner_id = (select auth.uid())"
grep -q -E 'to anon|using \(true\)|security definer|disable row level security' <<<"$M" && fail "RLS bypass found"
ok "migration: RLS, grant to authenticated only, 4 owner-pinned policies, no bypass"

# 6. Data API request shapes in two-users.sh match the documented ones
T="$HERE/scripts/two-users.sh"
for s in '/auth/sign-up/email' '/auth/sign-in/email' '/auth/token' '/rest/notes' 'apikey: $KEY' 'Authorization: Bearer' 'hpk_v1.local'; do
  grep -qF "$s" "$T" || fail "two-users.sh lacks '$s'"
done
grep -qF "KEY=\"\${R069_KEY:-hpk_v1.local}\"" "$T" || fail "two-users.sh cannot take the cloud publishable key from R069_KEY"
ok "two-users.sh uses the documented auth and Data API calls"

# 7. RLS assertion logic (the jq that decides pass/fail), on canned responses
shared() { jq -n --argjson a "$1" --argjson b "$2" '[$a[].id] - ([$a[].id] - [$b[].id]) | length'; }
[[ "$(shared '[{"id":1},{"id":3}]' '[{"id":2}]')" == "0" ]] || fail "disjoint sets should share 0"
[[ "$(shared '[{"id":1},{"id":2}]' '[{"id":2}]')" == "1" ]] || fail "overlap should be detected"
ok "RLS overlap check detects shared rows"

# 8. Safety: no cloud create/deploy in scripts that run by default; Emulator probe refuses a non-Emulator endpoint
if grep -n -E '^[^#]*(^|[;&|(] *| )aws amplifygen3 (create|deploy|app create)' "$HERE/run.sh" "$HERE/teardown.sh" "$HERE/scripts/"*.sh >/dev/null; then
  fail "cloud create/deploy found in a default script"
fi
grep -q 'refusing to run' "$HERE/emulator-probe.sh" || fail "probe lacks the endpoint guard"
ok "no cloud create/deploy outside the Emulator probe; probe guards its endpoint"

# 9. Operator policy for the cloud deploy: valid JSON, no admin wildcard, "*" only where an action has no resource type
P="$HERE/docs/operator-policy.json"
jq -e '.Statement | length > 0' "$P" >/dev/null || fail "operator policy is not valid JSON"
jq -e '[.Statement[].Action] | flatten | map(select(. == "*" or endswith(":*"))) | length == 0' "$P" >/dev/null || fail "wildcard action in operator policy"
jq -e '[.Statement[] | select(.Resource == "*") | .Sid] == ["AmplifyNoResourceLevelSupport","ListsForTeardownCheckNoResourceType"]' "$P" >/dev/null || fail "Resource * outside the two statements for actions with no resource type"
jq -e '[.Statement[] | select(.Sid == "AmplifyNoResourceLevelSupport") | .Action[]] | all(startswith("amplifygen3:"))' "$P" >/dev/null || fail "Resource * grants a non-Amplify action"
jq -e '[.Statement[] | select(.Sid == "ListsForTeardownCheckNoResourceType") | .Action[]] | sort == ["iam:ListRoles","logs:DescribeLogGroups"]' "$P" >/dev/null || fail "the teardown-check statement grants more than the two read-only lists"
jq -e '.Statement[] | select(.Action == "iam:PassRole") | .Condition.StringEquals["iam:PassedToService"] == "amplifygen3.amazonaws.com"' "$P" >/dev/null || fail "iam:PassRole lacks iam:PassedToService"
grep -q 'docs/operator-policy.json' "$HERE/README.md" || fail "README does not point at the operator policy"
grep -q -i 'use an admin role' "$HERE/README.md" && fail "README recommends an admin role"
ok "operator policy: no wildcard action, * only for Amplify actions without a resource type, PassRole scoped; README points at it"

# 10. Ownership: teardown removes Docker objects by name only when run.sh recorded them; probe deletes only its own app
grep -q 'owned_names c' "$HERE/teardown.sh" || fail "teardown does not use the ownership ledger"
grep -n -E 'docker (rm|volume rm|network rm)' "$HERE/teardown.sh" | grep -v -E 'owned_names|check first|td_left|^[0-9]+:#' >/dev/null && fail "teardown removes a Docker object without the ledger"
grep -q 'record_owned' "$HERE/run.sh" || fail "run.sh does not record what it started"
grep -q 'workdir_is_ours' "$HERE/teardown.sh" || fail "teardown does not check the workdir pointer"
grep -q -- '--endpoint-url "\$AWS_ENDPOINT_URL"' "$HERE/emulator-probe.sh" || fail "probe does not pin the endpoint on every call"
grep -q 'CREATED' "$HERE/emulator-probe.sh" || fail "probe deletes an app it did not create"
ok "teardown and the Emulator probe only touch what this demo created"

# 11. Suppressions carry a reason
grep -q 'gitleaks:allow (' "$HERE/run.sh" || fail "run.sh gitleaks suppression has no reason"
grep -q 'checkov:skip=CKV_SECRET_6: .\{20,\}' "$HERE/config.example.yaml" || fail "config.example.yaml checkov suppression has no reason"
grep -q 'pragma: allowlist secret' "$HERE/config.example.yaml" || fail "config.example.yaml lacks the detect-secrets pragma"
ok "scanner suppressions state their reason"

# 12. --help works offline
"$HERE/run.sh" --help | grep -q -- '--emulator' || fail "run.sh --help"
ok "run.sh --help"

# 13. Role writes: roles the operator names (r069-notes-*) need the permissions boundary. The roles `create` makes
#     (no boundary option) are only this app's two environment roles and the service role, each with one managed policy.
#     The boundary grants no IAM and no wildcard action.
B="$HERE/docs/permissions-boundary.json"
BARN='arn:aws:iam::ACCOUNT_ID:policy/r069-notes-boundary'
R='arn:aws:iam::ACCOUNT_ID:role/'
WRITES='["iam:CreateRole","iam:DeleteRole","iam:AttachRolePolicy","iam:DetachRolePolicy"]'
jq -e --arg b "$BARN" --arg r "$R" --argjson w "$WRITES" '[.Statement[] | select(.Effect == "Allow") | select([.Action] | flatten | any(IN($w[])))
  | select([.Resource] | flatten | any(. == ($r + "r069-notes-*")))]
  | length > 0 and all(.Condition.StringEquals["iam:PermissionsBoundary"] == $b)' "$P" >/dev/null || fail "a write on r069-notes-* roles lacks the boundary condition"
jq -e --arg r "$R" --argjson w "$WRITES" '[.Statement[] | select(.Effect == "Allow") | select([.Action] | flatten | any(IN($w[]))) | [.Resource] | flatten[]]
  | unique == ([$r + "Amplify-r069-notes-preview-role-*", $r + "Amplify-r069-notes-production-role-*", $r + "r069-notes-*", $r + "service-role/AmplifyGen3ServiceRole"] | sort)' "$P" >/dev/null \
  || fail "a role write reaches a role outside r069-notes-*, this app's environment roles and the service role"
jq -e '[.Statement[] | select(.Effect == "Allow") | select([.Action] | flatten | any(IN("iam:AttachRolePolicy","iam:DetachRolePolicy")))]
  | all(.Condition.ArnEquals["iam:PolicyARN"] | IN("arn:aws:iam::aws:policy/PowerUserAccess","arn:aws:iam::aws:policy/service-role/AmplifyGen3ServiceRolePolicy"))' "$P" >/dev/null \
  || fail "an attach statement allows a policy other than PowerUserAccess or AmplifyGen3ServiceRolePolicy"
jq -e --arg r "$R" '.Statement[] | select(.Effect == "Allow") | select([.Action] | flatten | any(. == "iam:AttachRolePolicy")) | select([.Resource] | flatten | any(. == ($r + "service-role/AmplifyGen3ServiceRole")))
  | .Condition.ArnEquals["iam:PolicyARN"] == "arn:aws:iam::aws:policy/service-role/AmplifyGen3ServiceRolePolicy"' "$P" >/dev/null \
  || fail "the service role may get a policy other than AmplifyGen3ServiceRolePolicy"
jq -e '[.Statement[] | select(.Effect == "Allow") | select([.Action] | flatten | any(. == "iam:DeleteRole")) | [.Resource] | flatten[]] | all(test("AmplifyGen3ServiceRole") | not)' "$P" >/dev/null \
  || fail "the operator may delete the account-wide service role"
jq -e '.Statement[] | select(.Effect == "Deny") | [.Action] | flatten | (index("iam:PutRolePermissionsBoundary") and index("iam:DeleteRolePermissionsBoundary") and index("iam:PutRolePolicy"))' "$P" >/dev/null \
  || fail "operator policy does not deny removing the boundary"
jq -e '[.Statement[].Resource] | flatten | all(test("ROLE_NAME_PREFIX") | not)' "$P" >/dev/null || fail "ROLE_NAME_PREFIX placeholder left in the operator policy"
jq -e '[.Statement[].Action] | flatten | all((startswith("iam:") or . == "*" or endswith(":*")) | not)' "$B" >/dev/null || fail "boundary grants an IAM or wildcard action"
jq -e '[.Statement[].Resource] | flatten | all(. != "*")' "$B" >/dev/null || fail "boundary has Resource *"
ok "operator policy: role writes need r069-notes-boundary, boundary removal denied; boundary has no IAM or wildcard"

# 14. Cross-user write and anonymous checks in two-users.sh, on canned responses
grep -qF '.code == "42501"' "$T" || fail "two-users.sh does not assert the anonymous 42501"
grep -q 'write_other "$JB" "$m"' "$T" || fail "two-users.sh does not try a cross-user PATCH/DELETE"
nothing() { jq -e 'type == "array" and length == 0' <<<"$1" >/dev/null 2>&1; }
nothing '[]' || fail "an empty write result must pass"
nothing '[{"id":1}]' && fail "a write that changed a row must fail"
nothing '{"code":"42501"}' && fail "an error object must fail"
jq -e '.code == "42501"' <<<'[]' >/dev/null 2>&1 && fail "rows for anon must fail the 42501 check"
ok "cross-user PATCH/DELETE and anonymous checks reject leaked rows"

# 15. Docker leftovers, with stub docker and aws (nothing real runs): run.sh's ledger records a network that
#     appears, default teardown does not report PASS while it is left, and --all --yes removes it.
BASE_PATH="$PATH"
SB="$(mktemp -d)"; trap 'rm -rf "$SB"' EXIT
mkdir -p "$SB/bin"; : >"$SB/objects"
cat >"$SB/bin/docker" <<'STUB'
#!/usr/bin/env bash
o="$STUB_OBJECTS"; f="${*: -1}"; pre="${f%%\{\{*}"   # honour a literal prefix in --format, as in 'c {{.Names}}'
list() { sed -n "s/^$1 /$pre/p" "$o"; }
case "$1 $2" in
  "info "*) exit 0 ;;
  "ps -a"|"ps --format") list c ;;
  "volume ls") list v ;;
  "network ls") list n ;;
  "network rm") grep -vxF "n $3" "$o" >"$o.new" || true; mv "$o.new" "$o" ;;
  *) exit 0 ;;
esac
STUB
printf '#!/usr/bin/env bash\nexit 0\n' >"$SB/bin/aws"
chmod +x "$SB/bin/docker" "$SB/bin/aws"
printf 'workdir: %s/R069-work\n' "$SB" >"$SB/config.yaml"
mkdir -p "$SB/R069-work/run-1"; printf '%s\n' "$SB/R069-work/run-1" >"$SB/R069-work/current"; : >"$SB/R069-work/run-1/amplify.jsonc"
NET='amplify_r069-notes-1c6709_net'
(
  export PATH="$SB/bin:$PATH" STUB_OBJECTS="$SB/objects" CONFIG_FILE="$SB/config.yaml"
  unset AWS_REGION AWS_DEFAULT_REGION   # the stub aws answers no region, so the cloud part is skipped here
  # shellcheck source=../scripts/env.sh
  source "$HERE/scripts/env.sh"
  before="$SB/before"; docker_snapshot >"$before"
  printf 'n %s\nn bridge\n' "$NET" >>"$SB/objects"
  record_owned "$before"
  grep -qxF "n $NET" "$OWNED_FILE" || fail "record_owned did not record the stack network"
  grep -q bridge "$OWNED_FILE" && fail "record_owned recorded a network that is not this demo's"
  if out="$("$HERE/teardown.sh" 2>&1)"; then fail "default teardown passed while $NET is left: $out"; fi
  grep -q "Still there: Docker networks $NET" <<<"$out" || fail "default teardown did not report $NET: $out"
  grep -q PASS <<<"$out" && fail "default teardown printed PASS with $NET left"
  [[ -f "$OWNED_FILE" && -d "$SB/R069-work" ]] || fail "default teardown dropped the ledger or workdir while a recorded object is left"
  out="$("$HERE/teardown.sh" --all --yes 2>&1)" || fail "teardown --all failed: $out"
  grep -qx "n $NET" "$SB/objects" && fail "teardown --all left the recorded network"
  grep -qx 'n bridge' "$SB/objects" || fail "teardown --all removed a network it did not record"
  out="$("$HERE/teardown.sh" --check 2>&1)" || fail "teardown --check failed: $out"
  grep -q 'Nothing left' <<<"$out" || fail "teardown --check does not say when nothing is left: $out"
) || exit 1
grep -q 'trap on_exit EXIT' "$HERE/run.sh" || fail "run.sh does not record and stop on every exit path"
ok "ledger records the stack network; teardown reports it instead of PASS; --all removes only recorded objects"

# 16. Cloud teardown, with a stub aws that keeps a fake account in files (nothing real runs). The stub ignores
#     --log-group-name-prefix and --query, so teardown's own name checks are what keep the decoys safe.
CS="$SB/cloud"; mkdir -p "$CS/bin"; cp "$SB/bin/docker" "$CS/bin/docker"; : >"$CS/objects"
cat >"$CS/bin/aws" <<'STUB'
#!/usr/bin/env bash
s="$STUB_AWS"; printf '%s\n' "$*" >>"$s/calls"
has() { grep -qxF "$1" "$s/$2"; }
drop() { grep -vxF "$1" "$s/$2" >"$s/$2.new" || true; mv "$s/$2.new" "$s/$2"; }
case "$1 $2" in
  "sts get-caller-identity") echo '{"Account":"123456789012"}' ;;
  "amplifygen3 app")
    case "$3" in
      get) if has "$5" apps; then printf '{"name":"%s"}\n' "$5"; else echo "App '$5' not found." >&2; exit 1; fi ;;
      delete) has "$5" apps || exit 1; drop "$5" apps
        grep -vE "^Amplify-$5-(preview|production)-role-" "$s/roles" >"$s/roles.new" || true; mv "$s/roles.new" "$s/roles" ;;
      list) if [[ -s "$s/apps" ]]; then cat "$s/apps"; else echo "No apps found in this account and region."; fi ;;
    esac ;;
  "logs describe-log-groups") tr '\n' '\t' <"$s/logs"; echo ;;
  "logs delete-log-group") drop "$4" logs ;;
  "iam list-roles") tr '\n' '\t' <"$s/roles"; echo ;;
  "iam get-role") if has "$4" roles; then echo "arn:aws:iam::123456789012:role/service-role/$4"; else echo "An error occurred (NoSuchEntity)" >&2; exit 254; fi ;;
  "iam delete-role") drop "$4" roles ;;
  *) exit 0 ;;
esac
STUB
chmod +x "$CS/bin/aws"
printf 'workdir: %s/R069-work\n' "$CS" >"$CS/config.yaml"
printf 'r069-notes\n' >"$CS/apps"
printf '%s\n' /aws/amplifygen3/r069-notes/build /aws/amplifygen3/r069-notes/preview/database-logs \
  /aws/amplifygen3/r069-notes/production/access-logs /aws/amplifygen3/r069-notes/production/database-logs \
  /aws/amplifygen3/r069-notes-2/build /aws/amplifygen3/other/build >"$CS/logs"
printf '%s\n' Amplify-r069-notes-preview-role-ab12 Amplify-r069-notes-production-role-cd34 \
  Amplify-r069-notes-2-preview-role-zz99 AmplifyGen3ServiceRole unrelated-role >"$CS/roles"
# td ARGS -> teardown.sh against the stub account in us-west-2
td() {
  PATH="$CS/bin:$BASE_PATH" STUB_OBJECTS="$CS/objects" STUB_AWS="$CS" CONFIG_FILE="$CS/config.yaml" \
    AWS_REGION=us-west-2 AWS_DEFAULT_REGION='' R069_AMPLIFY_REGIONS='' "$HERE/teardown.sh" "$@"
}
{
  snap() { cat "$CS/apps" "$CS/logs" "$CS/roles"; }
  before="$(snap)"
  out="$(td --check 2>&1)" || fail "teardown --check failed: $out"
  [[ "$(snap)" == "$before" ]] || fail "teardown --check changed the cloud state"
  grep -E '^(amplifygen3 app delete|logs delete|iam (delete|detach))' "$CS/calls" && fail "teardown --check made a delete call"
  for s in 'found: Amplify app r069-notes in us-west-2' 'found: log groups /aws/amplifygen3/r069-notes/build' \
           'found: IAM roles Amplify-r069-notes-preview-role-ab12 Amplify-r069-notes-production-role-cd34' 'kept: IAM role service-role/AmplifyGen3ServiceRole'; do
    grep -qF "$s" <<<"$out" || fail "teardown --check did not report '$s': $out"
  done
  grep -q 'Nothing left' <<<"$out" && fail "teardown --check said nothing is left while the app exists"
  td --check --delete-service-role >/dev/null 2>&1 && fail "--check accepted --delete-service-role"

  out="$(td --cloud 2>&1)" || fail "teardown --cloud failed: $out"
  [[ ! -s "$CS/apps" ]] || fail "teardown --cloud left the app"
  [[ "$(cat "$CS/logs")" == "$(printf '%s\n' /aws/amplifygen3/r069-notes-2/build /aws/amplifygen3/other/build)" ]] \
    || fail "teardown --cloud did not delete exactly this app's log groups: $(cat "$CS/logs")"
  for r in Amplify-r069-notes-2-preview-role-zz99 unrelated-role; do grep -qxF "$r" "$CS/roles" || fail "$r is gone: not this app's role"; done
  grep -qxF AmplifyGen3ServiceRole "$CS/roles" || fail "teardown --cloud deleted the service role without --delete-service-role"
  grep -q 'kept: IAM role service-role/AmplifyGen3ServiceRole' <<<"$out" || fail "teardown --cloud did not report the service role: $out"
  grep -q 'Cloud teardown complete in us-west-2' <<<"$out" || fail "teardown --cloud did not end on PASS: $out"

  printf 'someone-elses-app\n' >"$CS/apps"
  out="$(td --cloud --delete-service-role 2>&1)" || fail "teardown --cloud --delete-service-role failed: $out"
  grep -qxF AmplifyGen3ServiceRole "$CS/roles" || fail "the service role was deleted while another Amplify Gen 3 app exists"
  grep -qxF someone-elses-app "$CS/apps" || fail "teardown deleted an app that is not r069-notes"
  : >"$CS/apps"
  out="$(td --cloud --delete-service-role 2>&1)" || fail "teardown --cloud --delete-service-role failed: $out"
  grep -qxF AmplifyGen3ServiceRole "$CS/roles" && fail "--delete-service-role did not delete the service role with no app left"

  out="$(td --check 2>&1)" || fail "teardown --check failed: $out"
  grep -q 'Nothing left: .* no app r069-notes, log groups or environment roles in us-west-2' <<<"$out" || fail "teardown --check after cloud teardown: $out"
}
ok "cloud teardown: --check deletes nothing; --cloud removes only r069-notes and its log groups; service role only on request with no app left"

echo "All checks passed."
