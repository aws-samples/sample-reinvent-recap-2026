#!/usr/bin/env bash
# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
# Runs ./run.sh (Emulator mode) and asserts the output. Exit 0 means the demo behaves as documented.
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib.sh
source "$HERE/lib.sh"

out="$(mktemp "${TMPDIR:-/tmp}/r093-verify.XXXXXX")"
trap 'rm -f "$out"' EXIT
"$HERE/run.sh" >"$out" 2>&1 || { cat "$out"; die "run.sh failed"; }

FAILS=0
expect() { if grep -q -- "$1" "$out"; then ok "$2"; else printf '\033[1;31mFAIL\033[0m %s\n' "$2"; FAILS=$((FAILS + 1)); fi; }
expect 'SERVICE_AFFILIATED  *$'                      "table shows UsageMode SERVICE_AFFILIATED"
expect 'ServiceAffiliation  *| -  *| IAM_WORKLOAD_IDENTITY' "table shows the ServiceAffiliation value and '-' for the general-purpose CA"
expect 'ENFORCED  associations only on a service-affiliated CA' "association on a general-purpose CA is refused"
expect 'ENFORCED  one resource, one CA'              "one resource cannot join two CAs"
expect 'Associations left: 0'                        "association removed before the CA was deleted"
expect 'ACCEPTED  delete CA while associated\|ENFORCED  delete refused while associated' "delete-while-associated outcome reported"
expect 'teardown complete'                           "teardown complete"
[[ "$FAILS" == 0 ]] || die "$FAILS check(s) failed"
ok "verify passed"
