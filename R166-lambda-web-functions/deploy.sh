#!/usr/bin/env bash
# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
# Deploy the unchanged app/ folder as an AWS Lambda Web Function and print its HTTPS URL.
#
#   ./deploy.sh [--profile NAME] [--region NAME] [--config FILE] [--yes]
#
# The public endpoint is bounded (--max-environments, --rate-limit) and the one route that spends CPU,
# POST /api/cpu, is closed unless the request carries a token this script generates for each deploy.
#
# Uses the documented one-command deploy (aws lambda-web deploy). On first use it creates the Web
# Function, its first revision, an endpoint (default name "dev"), an execution role named
# awscli-lambdaweb-<name>, and (if missing) a versioned S3 bucket that all CLI-deployed Web Functions
# in the Region share. Running it again uploads a new revision and points the endpoint at it.
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=../_shared/lib/common.sh
source "$HERE/../_shared/lib/common.sh"
require_cmd aws node

YES=0; PROFILE_FLAG=""; REGION_FLAG=""; CONFIG_FILE=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    --yes) YES=1 ;;
    --profile) PROFILE_FLAG="${2:?}"; shift ;;
    --region) REGION_FLAG="${2:?}"; shift ;;
    --config) CONFIG_FILE="${2:?}"; shift ;;
    -h|--help) sed -n '4,14p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) die "Unknown option '$1'." ;;
  esac; shift
done
if [[ -z "$CONFIG_FILE" && -f "$HERE/config.yaml" ]]; then CONFIG_FILE="$HERE/config.yaml"; fi
export CONFIG_FILE
NAME="$(cfg_get function_name r166-web-dashboard)"
ENDPOINT="$(cfg_get endpoint_name dev)"
AUTH="$(cfg_get auth_type ApplicationManaged)"
TIMEOUT="$(cfg_get timeout_seconds 300)"   # per-request limit; the default (30 s) would cut the dashboard stream every 30 s
MAX_ENV="$(cfg_get max_environments 20)"   # upper bound on execution environments, so a flood cannot scale the bill
RATE="$(cfg_get rate_limit 500)"           # requests per second the endpoint accepts; the rest get HTTP 429
PROFILE="${PROFILE_FLAG:-$(cfg_get profile "")}"; REGION="${REGION_FLAG:-$(cfg_get region us-east-1)}"
# Reject odd values here: they reach the AWS CLI and the Web Function configuration.
[[ "$NAME" =~ ^[A-Za-z0-9]([A-Za-z0-9_-]{0,62}[A-Za-z0-9])$ ]] || die "function_name '$NAME' must be 2-64 letters, digits, - or _, and not start or end with - or _."
[[ "$ENDPOINT" =~ ^[A-Za-z0-9]([A-Za-z0-9_-]{0,62}[A-Za-z0-9])?$ ]] || die "endpoint_name '$ENDPOINT' must be letters, digits, - or _."
[[ "$AUTH" == "ApplicationManaged" || "$AUTH" == "IamAuth" ]] || die "auth_type must be ApplicationManaged or IamAuth, not '$AUTH'."
[[ "$TIMEOUT" =~ ^[0-9]{1,4}$ && "$MAX_ENV" =~ ^[0-9]{1,5}$ && "$RATE" =~ ^[0-9]{1,5}$ ]] || die "timeout_seconds, max_environments and rate_limit must be whole numbers."
[[ "$REGION" =~ ^[a-z]{2}-[a-z]+-[0-9]$ ]] || die "region '$REGION' does not look like an AWS Region."
leave_emulator_env
[[ -n "$PROFILE" ]] && export AWS_PROFILE="$PROFILE"
export AWS_REGION="$REGION" AWS_DEFAULT_REGION="$REGION" AWS_PAGER=""

aws lambda-web help >/dev/null 2>&1 || die "Your AWS CLI has no 'lambda-web' commands. Update the AWS CLI v2 to the latest version."
info "Checking which AWS account these credentials belong to"
IDENTITY="$(aws sts get-caller-identity --query '[Account,Arn]' --output text 2>&1)" \
  || die "Could not get credentials. Sign in first (for example 'aws sso login --profile <name>'), or pass --profile.
$IDENTITY"
log "  Account / identity: $IDENTITY"
log "  Region:             $REGION"
log "  Web Function:       $NAME (endpoint '$ENDPOINT', auth $AUTH)"
if [[ "$AUTH" == "ApplicationManaged" ]]; then
  warn "The endpoint will be PUBLIC on the internet. Anyone with the URL can read the dashboard counters; only the CPU button needs the demo token. Delete it after the demo with ./teardown.sh --real-aws."
fi
log "  Limits:             at most $MAX_ENV execution environments, $RATE requests per second (HTTP 429 above that)"
log "  Cost: a demo run is a few cents at most; memory is billed while environments exist, so tear down when done."
if [[ "$YES" != "1" ]]; then
  read -r -p "Deploy to this account? [y/N] " ans
  [[ "$ans" == "y" || "$ans" == "Y" ]] || die "Cancelled. Nothing was created."
fi

# A new random token for every deploy. It is stored in the Web Function's environment variables
# (encrypted at rest by Lambda) and shown once, inside the dashboard URL fragment.
TOKEN="$(node -e 'process.stdout.write(require("crypto").randomBytes(16).toString("hex"))')"
[[ "$TOKEN" =~ ^[0-9a-f]{32}$ ]] || die "Could not generate the demo token."

info "Deploying app/ with: aws lambda-web deploy --name $NAME --code app --endpoint-name $ENDPOINT --auth-type $AUTH --timeout-seconds $TIMEOUT --max-environments $MAX_ENV --rate-limit $RATE --env R166_CPU_TOKEN=<generated> --create"
aws lambda-web deploy --name "$NAME" --code "$HERE/app" --endpoint-name "$ENDPOINT" --auth-type "$AUTH" \
  --timeout-seconds "$TIMEOUT" --max-environments "$MAX_ENV" --rate-limit "$RATE" \
  --env "R166_CPU_TOKEN=$TOKEN" --create --tags demo=reinvent-2026-recap --tags release=R166

DOMAIN="$(aws lambda-web get-web-function-endpoint --function-name "$NAME" --endpoint-name "$ENDPOINT" --query domainName --output text)"
URL="https://$DOMAIN"
mkdir -p "$HERE/out"; printf '%s\n' "$URL" >"$HERE/out/url.txt"
# The token sits after '#', so a browser keeps it local: it is not sent to the server or logged.
( umask 077; printf '%s\n' "$URL/#token=$TOKEN" >"$HERE/out/dashboard-url.txt" )
ok "Live at $URL"
log "  Open this URL in a browser to use the Generate CPU load button: $URL/#token=$TOKEN"
log "  Saved to out/url.txt (no token) and out/dashboard-url.txt (with token). Try: curl -s $URL/api/stats"
