#!/usr/bin/env bash
# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
# Independent check of the sample repository: runs its pytest suite.
#   ./verify.sh            the shipped sample_repo/ should FAIL (one deliberate bug): exit 0 means "as expected"
# It takes no directory argument: running pytest on an arbitrary folder would run its code with your
# environment and home directory, outside the agent's sandbox.
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
[[ $# -eq 0 ]] || { echo "verify.sh takes no arguments. It checks the shipped sample_repo/ only." >&2; exit 2; }
# shellcheck source=lib.sh
source "$HERE/lib.sh"
ensure_venv
WORK="$(mktemp -d)"; trap 'rm -rf "$WORK"' EXIT
mkdir -p "$WORK/repo" "$WORK/tmp"
cp -R "$HERE/sample_repo/." "$WORK/repo/"
# A private TMPDIR keeps pytest's temp folders out of the shared /tmp/pytest-of-<user> location.
if ( cd "$WORK/repo" && TMPDIR="$WORK/tmp" PYTHONDONTWRITEBYTECODE=1 "$VENV/bin/python" -m pytest -q -p no:cacheprovider ) >"$WORK/out.txt" 2>&1; then
  die "sample_repo tests pass, but one is meant to fail."
fi
tail -n 3 "$WORK/out.txt"
ok "sample_repo has the expected failing test."
