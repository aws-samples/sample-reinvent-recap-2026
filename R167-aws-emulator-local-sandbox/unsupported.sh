#!/usr/bin/env bash
# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
# Find an operation the Emulator does not implement and show how it fails: HTTP 501 NotImplemented,
# immediately, instead of silently doing the wrong thing.
#
# Which operations are not implemented changes with every Emulator release, so this script tries a
# list of candidates against the running Emulator and reports the first one that returns 501.
# The candidates come from operations the published fidelity tests recorded as 501 at the time of
# writing (see fidelity.sh), plus a few spares. If none of them returns 501 any more, that is good
# news: the Emulator now covers them, and the script says so.
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SHARED="$HERE/../_shared"
# shellcheck source=../_shared/lib/common.sh
source "$SHARED/lib/common.sh"
# shellcheck source=lib.sh
source "$HERE/lib.sh"
require_cmd aws

CONFIG_FILE="${CONFIG_FILE:-}"
if [[ -z "$CONFIG_FILE" && -f "$HERE/config.yaml" ]]; then CONFIG_FILE="$HERE/config.yaml"; fi
export CONFIG_FILE
PORT="$(cfg_port port 9297)"
emulator_healthy "$PORT" || die "No Emulator is running on port $PORT. Run ./run.sh, or start one with _shared/emulator/start-emulator.sh $PORT."
# shellcheck source=../_shared/emulator/emulator-env.sh
source "$SHARED/emulator/emulator-env.sh" "$PORT"
export AWS_MAX_ATTEMPTS=1 AWS_PAGER=""

# label|command. Each prints the CLI error text when refused. Some are write calls (for example
# dynamodb import-table); they are harmless only because emulator-env.sh above points every call at
# the local Emulator, and the script refuses to run when no healthy Emulator is on the port.
CANDIDATES=(
  "dynamodb ImportTable|aws dynamodb import-table --s3-bucket-source S3Bucket=demo-import --input-format CSV --table-creation-parameters TableName=demo-import,AttributeDefinitions=[{AttributeName=pk,AttributeType=S}],KeySchema=[{AttributeName=pk,KeyType=HASH}],BillingMode=PAY_PER_REQUEST"
  "dynamodb DescribeImport|aws dynamodb describe-import --import-arn arn:aws:dynamodb:us-east-1:000000000000:table/demo/import/01234567890123-abcdef01"
  "ec2 DescribeInstanceTypes|aws ec2 describe-instance-types --max-results 5"
  "kendra ListIndices|aws kendra list-indices"
  "iot DescribeEndpoint|aws iot describe-endpoint"
  "sagemaker ListNotebookInstances|aws sagemaker list-notebook-instances"
)

found=0
for entry in "${CANDIDATES[@]}"; do
  label="${entry%%|*}"; cmd="${entry#*|}"
  out="$(bash -c "$cmd" 2>&1 || true)"
  if printf '%s' "$out" | grep -qiE 'NotImplemented|HTTP 501|status code: 501'; then
    info "Not implemented yet: $label"
    log "  \$ ${cmd%% --*} ..."
    printf '%s\n' "$out" | head -n 3 | sed 's/^/  /' >&2
    ok "The Emulator answered HTTP 501 NotImplemented straight away. A test that hits this fails right there, so you know to use real AWS (or skip that step) for it."
    found=1
    break
  fi
done

if [[ "$found" == "0" ]]; then
  ok "None of the candidate operations returned 501 on this Emulator version, so it now covers them. Run fidelity.sh to see the current gaps."
fi
