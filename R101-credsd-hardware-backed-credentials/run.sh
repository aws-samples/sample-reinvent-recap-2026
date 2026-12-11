#!/usr/bin/env bash
# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
# R101 AWS Credential Daemon (credsd): AWS credentials sealed by your machine's hardware keystore.
#
#   ./run.sh               guided demo, pauses between steps (press Enter to go on)
#   ./run.sh --no-pause    run straight through
#   ./run.sh --step N      start at step N (1-7), for example after a sign-in in an earlier run
#   ./run.sh --only N      run only step N
#
# Options: --config FILE, -h/--help
#
# What it touches: your running credsd, through ONE demo credential (default name r101-demo) that
# teardown.sh removes; a demo AWS config file in out/; read-only AWS calls in the account you pick.
# It never reads or changes ~/.aws/credentials or your other credsd credentials.
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=../_shared/lib/common.sh
source "$HERE/../_shared/lib/common.sh"

PAUSE=1; START=1; ONLY=""; CONFIG_FILE=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    --no-pause) PAUSE=0 ;;
    --step) START="${2:?}"; shift ;;
    --only) ONLY="${2:?}"; shift ;;
    --config) CONFIG_FILE="${2:?}"; shift ;;
    -h|--help) sed -n '4,16p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) die "Unknown option '$1'. Try --help." ;;
  esac; shift
done
if [[ -z "$CONFIG_FILE" && -f "$HERE/config.yaml" ]]; then CONFIG_FILE="$HERE/config.yaml"; fi
export CONFIG_FILE
# Step 1 only writes a fake example file, so `--only 1` (the offline test) needs none of these.
[[ "$ONLY" == "1" ]] || require_cmd creds credsd aws python3

CRED="$(cfg_get credential_name r101-demo)"
SSO_PROFILE="$(cfg_get sso_profile default)"
START_URL="$(cfg_get start_url "")"; SSO_REGION="$(cfg_get sso_region "")"
ACCOUNT_ID="$(cfg_get account_id "")"; ROLE_NAME="$(cfg_get role_name "")"
REGION="$(cfg_get region us-east-1)"
# Both values are written unquoted into credential_process and passed to creds, so keep them plain.
[[ "$CRED" =~ ^[A-Za-z0-9._-]+$ ]] || die "credential_name '$CRED' must match ^[A-Za-z0-9._-]+\$ (check $CONFIG_FILE)."
[[ "$REGION" =~ ^[a-z0-9-]+$ ]] || die "region '$REGION' must match ^[a-z0-9-]+\$ (check $CONFIG_FILE)."
OUT="$HERE/out"; mkdir -p "$OUT"
# Command output goes to a local temp folder: synced folders (OneDrive, Dropbox) can time out on writes.
TMPD="$(mktemp -d)"; trap 'rm -rf "$TMPD"' EXIT
DEMO_CONFIG="$OUT/aws-config"   # a demo-only AWS config file; your ~/.aws/config is not changed
leave_emulator_env
unset AWS_ACCESS_KEY_ID AWS_SECRET_ACCESS_KEY AWS_SESSION_TOKEN
export AWS_PAGER=""

step() { # step N "title"
  CURRENT="$1"
  [[ "$1" -lt "$START" ]] && return 1
  [[ -n "$ONLY" && "$1" != "$ONLY" ]] && return 1
  echo; printf '\033[1;35m━━ Step %s. %s\033[0m\n' "$1" "$2"
  return 0
}
pause() { [[ "$PAUSE" == "1" ]] && { read -r -p $'\033[2m(Enter to continue)\033[0m ' _ || true; }; return 0; }
show() { printf '\033[1;36m$ %s\033[0m\n' "$*"; "$@"; }
DATA_DIR=""
# A stopped daemon makes `credsd status` exit non-zero; under set -e that would end the script silently.
[[ "$ONLY" == "1" ]] || DATA_DIR="$(credsd status 2>/dev/null | sed -n 's/^data dir: *//p' || true)"
LOG_FILE="$DATA_DIR/credsd.log"
need_data_dir() {
  [[ -n "$DATA_DIR" ]] || die "credsd did not report a data dir. Is it running? Check with: credsd status"
}
UID_NUM="$(id -u)"

# ---------------------------------------------------------------------------------------------
if step 1 "The problem: a long-lived key in a plaintext file"; then
  mkdir -p "$OUT/before"
  # AWS's documented example key, not a real one (allowlisted for secret scanners).
  EXAMPLE_KEY_ID="AKIAIOSFODNN7EXAMPLE"  # pragma: allowlist secret
  EXAMPLE_SECRET="wJalrXUtnFEMI/K7MDENG/bPxRfiCYEXAMPLEKEY"  # pragma: allowlist secret
  cat >"$OUT/before/credentials" <<INI
[default]
aws_access_key_id = $EXAMPLE_KEY_ID
aws_secret_access_key = $EXAMPLE_SECRET
INI
  log "This is what ~/.aws/credentials often looks like (AWS's example key, not a real one):"
  show cat "$OUT/before/credentials"
  log ""
  log "Any process running as you can read that file: your editor's plugins, a package's install"
  log "script, or a coding agent you asked to help. And the key never expires."
  pause
fi

# ---------------------------------------------------------------------------------------------
if step 2 "credsd is running, with a hardware-backed keystore"; then
  show credsd status 2>/dev/null
  log ""
  log "A daemon owns your credentials. Its master key lives in the platform keystore (the data protection"
  log "keychain on macOS, the TPM on Linux) and cannot be exported or copied off this machine."
  log "The 'backend' line above is the keystore credsd is actually using on this machine."
  pause
fi

# ---------------------------------------------------------------------------------------------
if step 3 "Sign in once; credsd seals the long-lived part"; then
  if creds list --format json 2>/dev/null | python3 -c "import json,sys; sys.exit(0 if any(c['name']==sys.argv[1] for c in json.load(sys.stdin)) else 1)" "$CRED"; then
    log "The demo credential '$CRED' already exists. Re-authenticating it if its session has lapsed."
    warn "This run reuses the existing credential '$CRED', and ./teardown.sh removes it. If you created it yourself (not this demo), set another credential_name in config.yaml."
    show creds list
  else
    if [[ -z "$START_URL" ]]; then
      START_URL="$(aws configure get sso_start_url --profile "$SSO_PROFILE" 2>/dev/null || true)"
      if [[ -z "$START_URL" ]]; then
        # Newer profiles point at an [sso-session NAME] block, which `aws configure get` does not read.
        SESSION="$(aws configure get sso_session --profile "$SSO_PROFILE" 2>/dev/null || true)"
        if [[ -n "$SESSION" ]]; then
          read -r START_URL S_REGION < <(python3 - "$SESSION" <<'PY'
import configparser, os, sys
c = configparser.RawConfigParser()
c.read(os.environ.get("AWS_CONFIG_FILE") or os.path.expanduser("~/.aws/config"))
s = "sso-session " + sys.argv[1]
print(c.get(s, "sso_start_url", fallback=""), c.get(s, "sso_region", fallback=""))
PY
)
          [[ -z "$SSO_REGION" ]] && SSO_REGION="$S_REGION"
        fi
      fi
    fi
    [[ -n "$SSO_REGION" ]] || SSO_REGION="$(aws configure get sso_region --profile "$SSO_PROFILE" 2>/dev/null || true)"
    [[ -n "$ACCOUNT_ID" ]] || ACCOUNT_ID="$(aws configure get sso_account_id --profile "$SSO_PROFILE" 2>/dev/null || true)"
    [[ -n "$ROLE_NAME" ]] || ROLE_NAME="$(aws configure get sso_role_name --profile "$SSO_PROFILE" 2>/dev/null || true)"
    [[ -n "$START_URL" && -n "$SSO_REGION" ]] || die "Could not find an IAM Identity Center start URL and Region in AWS profile '$SSO_PROFILE'. Set start_url and sso_region in config.yaml."
    ARGS=(--start-url "$START_URL" --sso-region "$SSO_REGION")
    [[ -n "$ACCOUNT_ID" && -n "$ROLE_NAME" ]] && ARGS+=(--account-id "$ACCOUNT_ID" --role-name "$ROLE_NAME")
    log "Using IAM Identity Center from profile '$SSO_PROFILE'. A browser opens for the sign-in."
    show creds bootstrap --credential "$CRED" --tag demo=reinvent-2026-recap aws-idc-sso "${ARGS[@]}"
  fi
  pause
fi

# ---------------------------------------------------------------------------------------------
if step 4 "What is on disk now: no secret in any file you can read"; then
  need_data_dir
  CALLER_DIR="$DATA_DIR/callers/$UID_NUM"
  log "The credential's settings (no secret in them):"
  python3 - "$CALLER_DIR/credentials.toml" "$CRED" <<'PY'
import sys, re
text = open(sys.argv[1]).read()
m = re.search(r"(?ms)^\[" + re.escape(sys.argv[2]) + r"\]\n(.*?)(?=^\[|\Z)", text)
print("[" + sys.argv[2] + "]\n" + (m.group(1).rstrip() if m else "(not found)"))
PY
  log ""
  log "The secret material, sealed by the keystore:"
  show ls -l "$CALLER_DIR/credentials/$CRED"
  log ""
  log "Searching every file under credsd's callers folder (binary files included) for a key or token in the clear:"
  if grep -ralE 'aws_secret_access_key|SecretAccessKey|accessToken|refreshToken' "$DATA_DIR/callers" 2>/dev/null; then
    warn "Found the files above. (Sealed files should not match.)"
  else
    ok "No file under credsd's callers folder holds a key or token in the clear."
  fi
  pause
fi

# ---------------------------------------------------------------------------------------------
# credential_process runs without a shell and maybe without your PATH (an SDK app or IDE), so write
# the absolute path to creds.
CREDS_BIN="$(command -v creds 2>/dev/null || echo creds)"
cat >"$DEMO_CONFIG" <<CFG
[profile $CRED]
region = $REGION
credential_process = "$CREDS_BIN" get --credential $CRED --format credential-process

[profile $CRED-readonly]
region = $REGION
credential_process = "$CREDS_BIN" get --credential $CRED --policy "file://$HERE/policies/list-buckets-only.json" --format credential-process
CFG

if step 5 "Use it: the AWS CLI asks credsd for a short-lived session"; then
  log "A demo AWS config file (your ~/.aws/config is untouched):"
  show cat "$DEMO_CONFIG"
  log ""
  show env AWS_CONFIG_FILE="$DEMO_CONFIG" aws sts get-caller-identity --profile "$CRED" --output table
  log ""
  log "What the CLI got: a session that expires, not a key that lives forever:"
  creds get --credential "$CRED" 2>/dev/null | python3 -c '
import json, sys, datetime
d = json.load(sys.stdin)
def find(o, *keys):
    if isinstance(o, dict):
        for k, v in o.items():
            if k in keys: return v
            r = find(v, *keys)
            if r: return r
    return None
exp = find(d, "Expiration", "expiration", "expires_at", "expiresAt")
akid = find(d, "AccessKeyId", "access_key_id", "accessKeyId") or ""
print(f"  access key id: {akid[:4]}... (a temporary ASIA key)" if akid else "  (no key id field found)")
print(f"  expires:       {exp}" if exp else "  (no expiry field found)")
'
  pause
fi

# ---------------------------------------------------------------------------------------------
if step 6 "Hand out less: a session narrowed for one job"; then
  log "The '$CRED-readonly' profile asks credsd for a session narrowed by this policy:"
  show cat "$HERE/policies/list-buckets-only.json"
  log ""
  log "Allowed by the policy:"
  if env AWS_CONFIG_FILE="$DEMO_CONFIG" aws s3api list-buckets --profile "$CRED-readonly" --query 'length(Buckets)' --output text >"$TMPD/allowed.txt" 2>&1; then
    ok "s3:ListAllMyBuckets works ($(cat "$TMPD/allowed.txt") buckets)"
  else
    warn "list-buckets failed: $(tail -n 1 "$TMPD/allowed.txt")"
  fi
  log "Not in the policy (a read-only call, so nothing changes even if it were allowed)."
  log "First with the full session, to show your role allows it; then with the narrowed one:"
  if env AWS_CONFIG_FILE="$DEMO_CONFIG" aws ec2 describe-regions --profile "$CRED" --query 'length(Regions)' --output text >"$TMPD/full.txt" 2>&1; then
    log "  full session: ec2:DescribeRegions works ($(cat "$TMPD/full.txt") Regions)"
    if env AWS_CONFIG_FILE="$DEMO_CONFIG" aws ec2 describe-regions --profile "$CRED-readonly" --output text >"$TMPD/denied.txt" 2>&1; then
      warn "describe-regions was allowed, which the policy should prevent."
    elif REASON="$(grep -oE 'UnauthorizedOperation|AccessDenied[A-Za-z]*' "$TMPD/denied.txt" | head -n 1)" && [[ -n "$REASON" ]]; then
      ok "ec2:DescribeRegions refused by AWS for the narrowed session: $REASON"
    else
      warn "describe-regions failed, but not with a permission error: $(tail -n 1 "$TMPD/denied.txt")"
    fi
  else
    warn "Your role itself does not allow ec2:DescribeRegions ($(tail -n 1 "$TMPD/full.txt")), so a refusal would prove nothing. Use a role that allows it (see README)."
  fi
  log ""
  log "Same sign-in, less power: the narrowed keys can only do what the policy allows."
  log "But a process running as you can still run 'creds get --credential $CRED' without --policy and"
  log "get your full role. For a coding agent, give it a dedicated agent credential with its own"
  log "boundary, and run it in a sandbox (for example Strands Box)."
  pause
fi

# ---------------------------------------------------------------------------------------------
if step 7 "Every request is audited, with the process tree that asked"; then
  need_data_dir
  # Read only what is appended after this point: a byte offset needs no timestamp or time zone.
  MARK="$(wc -c <"$LOG_FILE" 2>/dev/null | tr -d ' ' || true)"; MARK="${MARK:-0}"
  log "Two requests: one from this shell, one that declares itself an agent (--agentic):"
  creds get --credential "$CRED" >/dev/null 2>&1 || true
  creds get --credential "$CRED" --agentic >/dev/null 2>&1 || true
  sleep 1
  log "What credsd wrote to its log ($LOG_FILE):"
  python3 - "$LOG_FILE" "$MARK" <<'PY'
import json, re, sys
path, mark = sys.argv[1], int(sys.argv[2])
try:
    with open(path, "rb") as f:
        f.seek(mark)
        new = f.read().decode(errors="replace")
except OSError as e:
    print(f"  (could not read the log: {e.strerror}; `credsd status` shows the data dir)")
    sys.exit(0)
for line in new.splitlines():
    if "caller assessment" not in line:
        continue
    def field(name):
        m = re.search(name + r'=("([^"\\]|\\.)*"|\S+)', line)
        return m.group(1).strip('"') if m else "?"
    chain = []
    m = re.search(r'"chain":(\[.*?\]),"termination"', line)
    if m:
        try:
            chain = [c.get("comm") or c.get("binary_path", {}).get("path", "?") for c in json.loads(m.group(1))]
        except json.JSONDecodeError:
            pass
    print(f"  {line[11:19]}  signal={field('signal')}  agentic={field('agentic')}  claimed={field('claimed')}")
    if chain:
        print("            process tree: " + "  <-  ".join(chain))
PY
  log ""
  log "The daemon reads the caller from the kernel (no bearer token to steal), walks its process tree,"
  log "and records whether an agent harness is in it, even when the agent does not say so."
  pause
fi

[[ -n "$ONLY" ]] && exit 0
echo
ok "Demo complete. Remove the demo credential with ./teardown.sh (it asks for Touch ID or sudo approval)."
