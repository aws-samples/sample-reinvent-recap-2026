#!/usr/bin/env bash
# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
# Helpers shared by run.sh, real-aws.sh, teardown.sh and verify.sh. Source it; do not execute it.
# Requires: HERE (the demo folder). Bash 3.2 compatible.

# shellcheck source=../_shared/lib/common.sh
source "$HERE/../_shared/lib/common.sh"

CONFIG_FILE="${CONFIG_FILE:-$HERE/config.yaml}"
NAME_PREFIX="$(cfg_get name_prefix r093-pca)"
# name_prefix is placed in a JMESPath filter and decides which CAs teardown deletes, so it is allowlisted
# before anything else uses it: 3 to 32 lowercase letters, digits or hyphens, starting with a letter and
# not ending with a hyphen.
[[ "$NAME_PREFIX" =~ ^[a-z][a-z0-9-]{1,30}[a-z0-9]$ ]] \
  || die "name_prefix '$NAME_PREFIX' is not allowed. Use 3 to 32 lowercase letters, digits or hyphens, starting with a letter and not ending with a hyphen."

REGION="$(cfg_get region us-east-1)"
AFFILIATION_CODE="$(cfg_get service_affiliation_code IAM_WORKLOAD_IDENTITY)"
# shellcheck disable=SC2034  # used by run.sh and real-aws.sh
RESOURCE_ARN="$(cfg_get associated_resource_arn "arn:aws:iam::111122223333:workload-identity-provider/${NAME_PREFIX}-placeholder")"
KEY_ALGORITHM="$(cfg_get key_algorithm RSA_2048)"
DELETE_DAYS="$(cfg_get deletion_days 7)"
# shellcheck disable=SC2034  # used by run.sh and teardown.sh
EMULATOR_PORT="$(cfg_get emulator_port 9297)"
# shellcheck disable=SC2034  # used by real-aws.sh and teardown.sh
PROFILE="$(cfg_get profile "")"
TAG_KEY=demo
TAG_VALUE=reinvent-2026-recap

# The other values reach JSON, CLI shorthand and --region, so they are allowlisted too.
[[ "$REGION" =~ ^[a-z]{2}(-[a-z]+)+-[0-9]$ ]] \
  || die "region '$REGION' is not a Region name such as us-east-1."
case "$KEY_ALGORITHM" in
  RSA_2048|RSA_3072|RSA_4096|EC_prime256v1|EC_secp384r1|EC_secp521r1) ;;
  *) die "key_algorithm '$KEY_ALGORITHM' is not allowed. Use RSA_2048, RSA_3072, RSA_4096, EC_prime256v1, EC_secp384r1 or EC_secp521r1." ;;
esac
[[ "$DELETE_DAYS" =~ ^(7|[89]|[12][0-9]|30)$ ]] \
  || die "deletion_days '$DELETE_DAYS' is not allowed. Use a whole number from 7 to 30."
[[ "$AFFILIATION_CODE" =~ ^[A-Z][A-Z0-9_]{0,63}$ ]] \
  || die "service_affiliation_code '$AFFILIATION_CODE' is not allowed. Use uppercase letters, digits and underscores, such as IAM_WORKLOAD_IDENTITY."

# enter_emulator_env PORT -> source the shared Emulator environment, then drop the service-specific
# endpoint overrides it does not clear (AWS_ENDPOINT_URL_ACM_PCA wins over AWS_ENDPOINT_URL) and stop
# unless every call now goes to the local Emulator.
enter_emulator_env() {
  local v
  # shellcheck source=../_shared/emulator/emulator-env.sh
  source "$HERE/../_shared/emulator/emulator-env.sh" "$1" || die "Could not load the Emulator environment for port $1."
  for v in ${!AWS_ENDPOINT_URL_@}; do unset "$v"; done
  unset AWS_IGNORE_CONFIGURED_ENDPOINT_URLS
  [[ "${AWS_ENDPOINT_URL:-}" == https://127.0.0.1:* ]] \
    || die "AWS_ENDPOINT_URL is '${AWS_ENDPOINT_URL:-}', not the local Emulator. Nothing was created."
}

# on_emulator -> exit 0 only when the Emulator flag is set AND the endpoint really is the local Emulator
on_emulator() { [[ -n "${EMULATOR_ACTIVE_PORT:-}" && "${AWS_ENDPOINT_URL:-}" == https://127.0.0.1:* ]]; }

# pca ARGS... -> aws acm-pca ARGS... in the configured Region
pca() { aws acm-pca "$@" --region "$REGION"; }

# ca_config NAME -> the CertificateAuthorityConfiguration JSON for a root CA
ca_config() {
  printf '{"KeyAlgorithm":"%s","SigningAlgorithm":"%s","Subject":{"CommonName":"%s"}}' \
    "$KEY_ALGORITHM" "$(signing_algorithm_for "$KEY_ALGORITHM")" "$1"
}

# signing_algorithm_for KEY_ALGORITHM -> a SigningAlgorithm that matches the key
signing_algorithm_for() {
  case "$1" in
    RSA_*) echo SHA256WITHRSA ;;
    EC_prime256v1) echo SHA256WITHECDSA ;;
    EC_secp384r1) echo SHA384WITHECDSA ;;
    EC_secp521r1) echo SHA512WITHECDSA ;;
    *) echo SHA256WITHRSA ;;
  esac
}

# create_general_purpose NAME -> prints the new CA ARN
create_general_purpose() {
  pca create-certificate-authority \
    --certificate-authority-configuration "$(ca_config "$1")" \
    --certificate-authority-type ROOT \
    --usage-mode GENERAL_PURPOSE \
    --tags "Key=$TAG_KEY,Value=$TAG_VALUE" "Key=Name,Value=$1" \
    --query CertificateAuthorityArn --output text
}

# create_service_affiliated NAME -> prints the new CA ARN
create_service_affiliated() {
  pca create-certificate-authority \
    --certificate-authority-configuration "$(ca_config "$1")" \
    --certificate-authority-type ROOT \
    --usage-mode SERVICE_AFFILIATED \
    --service-affiliation "ServiceAffiliationCode=$AFFILIATION_CODE" \
    --tags "Key=$TAG_KEY,Value=$TAG_VALUE" "Key=Name,Value=$1" \
    --query CertificateAuthorityArn --output text
}

# activate_root_ca ARN -> self-signs the root CA (the one IssueCertificate call a service-affiliated
# CA still allows a caller) and imports the certificate, which moves the CA to ACTIVE.
activate_root_ca() {
  local arn="$1" tmp cert
  tmp="$(mktemp -d "${TMPDIR:-/tmp}/r093.XXXXXX")"
  # removes the folder on every return; the value is fixed now because $tmp is local
  # shellcheck disable=SC2064
  trap "rm -rf '$tmp'; trap - RETURN" RETURN
  pca get-certificate-authority-csr --certificate-authority-arn "$arn" --output text >"$tmp/ca.csr"
  cert="$(pca issue-certificate --certificate-authority-arn "$arn" --csr "fileb://$tmp/ca.csr" \
    --signing-algorithm "$(signing_algorithm_for "$KEY_ALGORITHM")" \
    --template-arn arn:aws:acm-pca:::template/RootCACertificate/V1 \
    --validity Value=365,Type=DAYS --query CertificateArn --output text)"
  pca wait certificate-issued --certificate-authority-arn "$arn" --certificate-arn "$cert"
  # printf adds the single trailing newline the API's certificate pattern allows
  printf '%s\n' "$(pca get-certificate --certificate-authority-arn "$arn" --certificate-arn "$cert" \
    --query Certificate --output text)" >"$tmp/ca.pem"
  pca import-certificate-authority-certificate --certificate-authority-arn "$arn" \
    --certificate "fileb://$tmp/ca.pem"
}

# ca_field ARN JMESPATH -> one field of DescribeCertificateAuthority (None becomes "-")
ca_field() {
  local v
  v="$(pca describe-certificate-authority --certificate-authority-arn "$1" \
    --query "CertificateAuthority.$2" --output text)"
  if [[ -z "$v" || "$v" == "None" ]]; then echo "-"; else echo "$v"; fi
}

# issue_end_entity ARN -> tries to issue a TLS end-entity certificate as the caller. A throwaway CSR
# is made with openssl. Prints the CertificateArn on success; returns the CLI exit code and the
# error text on stdout otherwise.
issue_end_entity() {
  local arn="$1" tmp rc out
  tmp="$(mktemp -d "${TMPDIR:-/tmp}/r093.XXXXXX")"
  # shellcheck disable=SC2064  # fix the value now: $tmp is local
  trap "rm -rf '$tmp'; trap - RETURN" RETURN
  # the throwaway key is never written to disk
  openssl req -new -newkey rsa:2048 -nodes -keyout /dev/null -subj "/CN=workload.example" \
    -out "$tmp/e.csr" 2>/dev/null
  set +e
  out="$(pca issue-certificate --certificate-authority-arn "$arn" --csr "fileb://$tmp/e.csr" \
    --signing-algorithm SHA256WITHRSA --validity Value=7,Type=DAYS \
    --template-arn arn:aws:acm-pca:::template/EndEntityCertificate/V1 \
    --query CertificateArn --output text 2>&1)"
  rc=$?
  set -e
  printf '%s\n' "$out" | sed -e '/^$/d'
  return "$rc"
}

# try_cmd LABEL CMD... -> runs a command that may be refused; sets TRY_RC and TRY_OUT, never exits.
try_cmd() {
  set +e
  # shellcheck disable=SC2034  # read by run.sh and real-aws.sh
  TRY_OUT="$("$@" 2>&1)"
  # shellcheck disable=SC2034
  TRY_RC=$?
  set -e
}

# error_line TEXT -> the "An error occurred (X) when calling ..." line, trimmed
error_line() { printf '%s\n' "$1" | grep -m1 'An error occurred' | sed -e 's/^aws: \[ERROR\]: //'; }

# live_cas_with_prefix -> ARNs (one per line) of the CAs this demo created: the common name starts with
# "<NAME_PREFIX>-" and the CA is not DELETED. Against real AWS the CA must also carry the tag
# demo=reinvent-2026-recap that create_* sets, so a CA that only shares the prefix is never deleted.
# The Emulator holds nothing but demo CAs, so the tag check is skipped there, but only when the endpoint
# really is the local Emulator (on_emulator), not on the EMULATOR_ACTIVE_PORT flag alone.
# Returns 1 when AWS cannot be queried, so a failed check is never read as "nothing to delete".
live_cas_with_prefix() {
  local arns arn mark
  arns="$(pca list-certificate-authorities --output text \
    --query "CertificateAuthorities[?starts_with(CertificateAuthorityConfiguration.Subject.CommonName, '${NAME_PREFIX}-') && Status!='DELETED'].Arn")" || return 1
  for arn in $arns; do
    [[ "$arn" == "None" ]] && continue
    if ! on_emulator; then
      mark="$(pca list-tags --certificate-authority-arn "$arn" --output text \
        --query "Tags[?Key=='${TAG_KEY}' && Value=='${TAG_VALUE}'].Key | [0]")" || return 1
      if [[ "$mark" != "$TAG_KEY" ]]; then
        warn "Leaving $arn alone: its name starts with '${NAME_PREFIX}-' but it lacks the tag ${TAG_KEY}=${TAG_VALUE}, so this demo did not create it."
        continue
      fi
    fi
    printf '%s\n' "$arn"
  done
}

# delete_ca ARN -> removes every association, disables an ACTIVE CA, deletes it. Idempotent.
delete_ca() {
  local arn="$1" status res
  status="$(ca_field "$arn" Status)"
  [[ "$status" == "DELETED" ]] && return 0
  for res in $(pca list-certificate-authority-associations --certificate-authority-arn "$arn" \
      --query 'Associations[].AssociatedResourceArn' --output text 2>/dev/null || true); do
    [[ "$res" == "None" ]] && continue
    pca delete-certificate-authority-association --certificate-authority-arn "$arn" \
      --associated-resource-arn "$res" >/dev/null
  done
  if [[ "$status" == "ACTIVE" ]]; then
    pca update-certificate-authority --certificate-authority-arn "$arn" --status DISABLED
  fi
  pca delete-certificate-authority --certificate-authority-arn "$arn" \
    --permanent-deletion-time-in-days "$DELETE_DAYS"
}

# delete_all_prefixed -> teardown core
delete_all_prefixed() {
  local arns arn n=0
  arns="$(live_cas_with_prefix)" || { warn "Could not list the CAs named '${NAME_PREFIX}-*', so nothing was deleted."; return 1; }
  for arn in $arns; do
    [[ "$arn" == "None" ]] && continue
    info "Deleting $arn"
    delete_ca "$arn"
    n=$((n + 1))
  done
  info "Deleted $n CA(s) with the prefix '$NAME_PREFIX'."
}

# side_by_side ARN_A ARN_B -> prints the comparison table
side_by_side() {
  local a="$1" b="$2" f
  printf '\n%-22s | %-26s | %-26s\n' "Field" "General-purpose CA" "Service-affiliated CA"
  printf '%s\n' "-----------------------+----------------------------+---------------------------"
  for f in "Status" "UsageMode" "ServiceAffiliation.ServiceAffiliationCode"; do
    printf '%-22s | %-26s | %-26s\n' "$(printf '%s' "$f" | sed 's/ServiceAffiliation.ServiceAffiliationCode/ServiceAffiliation/')" \
      "$(ca_field "$a" "$f")" "$(ca_field "$b" "$f")"
  done
  printf '\n'
}
