#!/usr/bin/env bash
# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
# Remove the demo credential from credsd and the demo files in out/.
#   ./teardown.sh
#   ./teardown.sh --check      read-only: say whether the credential and out/ exist (lists names only, never secrets)
#   ./teardown.sh --all --yes  same removal as plain ./teardown.sh, reported item by item
#   ./teardown.sh --config FILE  use the same config file you gave ./run.sh --config (or set CONFIG_FILE)
# credsd gates `creds remove`: it waits for Touch ID or sudo approval (see the credsd presence docs).
# That approval needs a person, also with --all --yes: the run waits until you approve.
# It does not touch your other credsd credentials, ~/.aws, or credsd itself.
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CHECK=0; CONFIG_ARG=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    --check) CHECK=1 ;;
    --all|--yes) ;;   # accepted for scripted cleanup; there is only one mode and the only prompt is credsd's own
    --config) CONFIG_ARG="${2:?--config needs a file}"; shift ;;
    -h|--help) sed -n '4,11p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "Unknown option '$1'. Try --help." >&2; exit 2 ;;
  esac; shift
done
# shellcheck source=../_shared/lib/common.sh
source "$HERE/../_shared/lib/common.sh"
[[ -z "$CONFIG_ARG" || -f "$CONFIG_ARG" ]] || die "Config file '$CONFIG_ARG' not found."
CONFIG_FILE="${CONFIG_ARG:-${CONFIG_FILE:-}}"; if [[ -z "$CONFIG_FILE" && -f "$HERE/config.yaml" ]]; then CONFIG_FILE="$HERE/config.yaml"; fi
export CONFIG_FILE
td_init "$HERE"
CRED="$(cfg_get credential_name r101-demo)"
[[ "$CRED" =~ ^[A-Za-z0-9._-]+$ ]] || die "credential_name '$CRED' must match ^[A-Za-z0-9._-]+\$ (check $CONFIG_FILE)."
DESC="credsd credential '$CRED' (stored on this Mac)"
REMOVE_CMD="creds remove --credential $CRED"

td_none "AWS resources (this demo only makes read-only AWS calls)"

# cred_state -> prints present | absent | unknown. Reads names only: `creds list` output is never shown.
cred_state() {
  local out i=0 p f
  command -v creds >/dev/null 2>&1 && command -v python3 >/dev/null 2>&1 || { echo unknown; return 0; }
  f="$(mktemp "${TMPDIR:-/tmp}/r101-td.XXXXXX")"
  creds list --format json >"$f" 2>/dev/null & p=$!
  while kill -0 "$p" 2>/dev/null; do   # no `timeout` on macOS: give credsd 10 s
    if [[ "$i" -ge 100 ]]; then kill "$p" 2>/dev/null || true; wait "$p" 2>/dev/null || true; rm -f "$f"; echo unknown; return 0; fi
    sleep 0.1; i=$((i + 1))
  done
  if ! wait "$p"; then rm -f "$f"; echo unknown; return 0; fi
  out="$(python3 -c "import json,sys
try:
    d=json.load(open(sys.argv[1]))
    print('present' if any(c.get('name')==sys.argv[2] for c in d) else 'absent')
except Exception:
    print('unknown')" "$f" "$CRED" 2>/dev/null || echo unknown)"
  rm -f "$f"; echo "$out"
}

state="$(cred_state)"
if [[ "$state" == unknown ]]; then
  if command -v creds >/dev/null 2>&1; then
    td_left "could not check $DESC (credsd did not answer)" "Start credsd, then: $(td_cmd --all --yes)"
  else
    td_none "$DESC (the creds command is not installed)"
  fi
elif [[ "$state" == absent ]]; then
  log "No credsd credential named '$CRED'."
  td_none "$DESC"
elif [[ "$CHECK" == 1 ]]; then
  td_found "$DESC"
else
  info "Removing credsd credential '$CRED' (approve with Touch ID or sudo when asked)"
  creds remove --credential "$CRED" || true
  if [[ "$(cred_state)" == absent ]]; then td_removed "$DESC"
  else td_left "$DESC" "Approve with Touch ID or sudo when asked: $REMOVE_CMD"; fi
fi

if [[ -e "$HERE/out" ]]; then
  if [[ "$CHECK" == 1 ]]; then td_found "demo files $HERE/out"
  elif rm -rf "$HERE/out"; then td_removed "demo files $HERE/out"
  else td_left "demo files $HERE/out" "rm -rf \"$HERE/out\""; fi
else
  td_none "demo files $HERE/out"
fi
[[ "$CHECK" == 1 ]] || ok "Teardown complete."
exit 0
