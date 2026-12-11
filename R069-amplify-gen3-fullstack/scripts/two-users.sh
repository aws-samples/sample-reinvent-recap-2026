#!/usr/bin/env bash
# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
# Two sign-in users, one Data API call each: row-level security returns only that user's notes.
# Needs the local stack running (./run.sh --keep), or a cloud deploy with R069_API and R069_KEY set
# from its /config.json ("url" and "key"). Uses only the documented HTTP API:
#   POST /auth/sign-up/email, POST /auth/sign-in/email, GET /auth/token, GET|POST /rest/notes
set -euo pipefail
# shellcheck source=env.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/env.sh"
require_cmd curl jq

API="${R069_API:-$(state endpoint)}"
[[ -n "$API" ]] || die "No local endpoint in $WORK/amplify.local.json. Start the stack: ./run.sh --keep"
KEY="${R069_KEY:-hpk_v1.local}"   # publishable key: the local stack's documented one; for the cloud, the "key" in /config.json
A="$(cfg_get user_a_email alice@example.com)"
B="$(cfg_get user_b_email bob@example.com)"
PW="$(cfg_get user_password Demo-passw0rd-2026)"   # throwaway, local stack only
JARS="$(mktemp -d)"; trap 'rm -rf "$JARS"' EXIT

# sign_in EMAIL -> prints a JWT. Signs the user up first if they do not exist yet.
sign_in() {
  local email="$1" jar body code
  jar="$JARS/jar-$(printf '%s' "$1" | tr -c 'A-Za-z0-9' _)"   # the email comes from config.yaml: never a path
  body="$(jq -nc --arg e "$email" --arg p "$PW" '{email:$e, password:$p, name:($e|split("@")[0])}')"
  code="$(curl -s -o "$JARS/out" -w '%{http_code}' -c "$jar" -X POST "$API/auth/sign-in/email" \
    -H "apikey: $KEY" -H 'content-type: application/json' -d "$body")"
  if [[ "$code" != "200" ]]; then
    code="$(curl -s -o "$JARS/out" -w '%{http_code}' -c "$jar" -X POST "$API/auth/sign-up/email" \
      -H "apikey: $KEY" -H 'content-type: application/json' -d "$body")"
    [[ "$code" == "200" ]] || die "Sign-up for $email failed ($code): $(cat "$JARS/out")"
    log "signed up $email"
  fi
  curl -sf -b "$jar" -H "apikey: $KEY" "$API/auth/token" | jq -r '.token'
}

add_note() {  # JWT TEXT
  curl -sf -X POST "$API/rest/notes" -H "apikey: $KEY" -H "Authorization: Bearer $1" \
    -H 'content-type: application/json' -H 'Prefer: return=representation' \
    -d "$(jq -nc --arg b "$2" '{body:$b}')" >/dev/null
}
list_notes() {  # JWT -> the same call for every user
  curl -sf "$API/rest/notes?select=id,body,owner_id&order=id" -H "apikey: $KEY" -H "Authorization: Bearer $1"
}
# write_other JWT METHOD ID -> the rows a PATCH or DELETE on note ID returned (RLS must make it [])
write_other() {
  if [[ "$2" == "PATCH" ]]; then
    curl -s -X PATCH "$API/rest/notes?id=eq.$3" -H "apikey: $KEY" -H "Authorization: Bearer $1" \
      -H 'Prefer: return=representation' -H 'content-type: application/json' -d '{"body":"edited by someone else"}'
  else
    curl -s -X DELETE "$API/rest/notes?id=eq.$3" -H "apikey: $KEY" -H "Authorization: Bearer $1" \
      -H 'Prefer: return=representation'
  fi
}

info "Signing in two users on $API"
JA="$(sign_in "$A")"; JB="$(sign_in "$B")"
[[ -n "$JA" && "$JA" != null && -n "$JB" && "$JB" != null ]] || die "Could not get a JWT for both users."

info "Each user adds a note"
add_note "$JA" "Alice: buy oat milk"
add_note "$JB" "Bob: book the re:Invent hotel"

info "Same request for both: GET /rest/notes?select=id,body,owner_id&order=id"
RA="$(list_notes "$JA")"; RB="$(list_notes "$JB")"
printf '\n%s sees %s note(s):\n' "$A" "$(jq length <<<"$RA")"; jq -r '.[] | "  #\(.id)  \(.body)"' <<<"$RA"
printf '\n%s sees %s note(s):\n' "$B" "$(jq length <<<"$RB")"; jq -r '.[] | "  #\(.id)  \(.body)"' <<<"$RB"

info "Without a sign-in (publishable key only, role anon)"
ANON="$(curl -s "$API/rest/notes" -H "apikey: $KEY")"
printf '  %s\n' "$ANON"
jq -e '.code == "42501"' <<<"$ANON" >/dev/null 2>&1 || die "The anonymous call did not get 42501 (no privilege): $ANON"

info "$B tries to edit and delete $A's note"
ID_A="$(jq -r '.[0].id // empty' <<<"$RA")"
[[ "$ID_A" =~ ^[0-9]+$ ]] || die "$A has no note to test against: $RA"
for m in PATCH DELETE; do
  W="$(write_other "$JB" "$m" "$ID_A")"
  printf '  %s -> %s\n' "$m" "$W"
  jq -e 'type == "array" and length == 0' <<<"$W" >/dev/null 2>&1 || die "Row-level security check failed: $m on someone else's note returned $W"
done
[[ "$(list_notes "$JA")" == "$RA" ]] || die "Row-level security check failed: $A's notes changed after $B's PATCH/DELETE"

# Row-level security check: no id is visible to both users, and each user sees only their own owner_id.
SHARED="$(jq -n --argjson a "$RA" --argjson b "$RB" '[$a[].id] - ([$a[].id] - [$b[].id]) | length')"
OWNERS_A="$(jq '[.[].owner_id] | unique | length' <<<"$RA")"
OWNERS_B="$(jq '[.[].owner_id] | unique | length' <<<"$RB")"
echo
if [[ "$SHARED" == "0" && "$OWNERS_A" -le 1 && "$OWNERS_B" -le 1 && "$(jq length <<<"$RA")" -ge 1 && "$(jq length <<<"$RB")" -ge 1 ]]; then
  ok "Row-level security: the same API call returned different rows per user, none shared."
else
  die "Row-level security check failed: shared=$SHARED ownersA=$OWNERS_A ownersB=$OWNERS_B"
fi
