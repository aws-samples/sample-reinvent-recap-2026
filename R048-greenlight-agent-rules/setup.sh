#!/usr/bin/env bash
# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
#
# Check (or install) the tools, build the Rust agent, deploy the refund gateway, record a few calls,
# and print the Greenlight steps that only you may run.
#
#   ./setup.sh                       everything, asks before deploying
#   ./setup.sh --yes                 no question before the deploy
#   ./setup.sh --local-only          tools, Python deps and the agent build only (no AWS)
#   ./setup.sh --install-greenlight  also download Greenlight's installer, show its SHA-256, ask,
#                                    then run it and build the Dogwood CLI
#
# Never attaches IAM policies, never approves or applies Greenlight policies. Safe to run again.
set -euo pipefail
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib.sh"

GL_INSTALLER_URL="https://downloads.aws.com/aws-greenlight/plugins/LTS/latest/install.sh"

# Download Greenlight's installer to a file, show its hash, and run it only after you say yes (or
# after the hash matches GREENLIGHT_INSTALLER_SHA256, if you set it). Never pipes curl into a shell.
install_greenlight() {
  local file hash a
  file="$(mktemp)"; INSTALLER_TMP="$file"
  trap 'rm -f "${INSTALLER_TMP:-}"' EXIT
  curl --proto '=https' --tlsv1.2 -fsSL -o "$file" "$GL_INSTALLER_URL"
  if command -v sha256sum >/dev/null 2>&1; then hash="$(sha256sum "$file" | cut -d' ' -f1)"
  else hash="$(shasum -a 256 "$file" | cut -d' ' -f1)"; fi
  info "Downloaded $GL_INSTALLER_URL ($(wc -c < "$file" | tr -d ' ') bytes), SHA-256 $hash"
  if [[ -n "${GREENLIGHT_INSTALLER_SHA256:-}" ]]; then
    [[ "$hash" == "$GREENLIGHT_INSTALLER_SHA256" ]] || die "SHA-256 does not match GREENLIGHT_INSTALLER_SHA256. Nothing was run."
    ok "SHA-256 matches GREENLIGHT_INSTALLER_SHA256"
  else
    read -r -p "Read the file first if you like. Run the installer now? [y/N] " a
    [[ "$a" == "y" || "$a" == "Y" ]] || die "Stopped, the installer was not run."
  fi
  bash "$file"
}

YES=0; LOCAL_ONLY=0; INSTALL_GL=0
for a in "$@"; do
  case "$a" in
    --yes) YES=1 ;;
    --local-only) LOCAL_ONLY=1 ;;
    --install-greenlight) INSTALL_GL=1 ;;
    -h|--help) sed -n '5,14p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) die "Unknown option '$a'. Try --help." ;;
  esac
done

if [[ ! -f "$HERE/config.yaml" ]]; then
  cp "$HERE/config.example.yaml" "$HERE/config.yaml"
  ok "Wrote config.yaml from config.example.yaml"
else
  ok "config.yaml exists"
fi

info "1/6 Tools"
require_cmd uv node npm cc curl unzip tar
command -v cargo >/dev/null 2>&1 && command -v rustup >/dev/null 2>&1 \
  || die "Rust is needed. Install it with rustup, from https://rustup.rs"
node -e 'process.exit(Number(process.versions.node.split(".")[0])>=20?0:1)' \
  || die "Node.js 20 or later is needed for the CDK CLI (found $(node --version))."
ensure_cdk
ok "$(uv --version), $(cargo --version | cut -d' ' -f1-2), Node $(node --version), CDK CLI $(cdk --version | cut -d' ' -f1)"

info "2/6 AWS Greenlight, the Dogwood CLI and the Kiro CLI"
if [[ "$INSTALL_GL" == "1" ]]; then
  warn "Greenlight's installer shows a plan and waits for you to press Return."
  install_greenlight
  if [[ ! -x "$DOGWOOD" ]]; then
    rustup toolchain install 1.97.1
    cargo +1.97.1 install --locked --root ~/policy-builder-deps dogwood-cli@1.1.0
  fi
fi
MISSING=0
if [[ -d "$GL_HOME" ]]; then ok "Greenlight toolkit in $GL_HOME"; else
  MISSING=1; warn "Greenlight is not installed. Run ./setup.sh --install-greenlight (it shows the installer's SHA-256 and asks first)."; fi
DW="$("$DOGWOOD" --version 2>/dev/null || true)"
if [[ "$DW" == "dogwood 1.1.0" ]]; then ok "$DW"; else
  MISSING=1
  warn "Dogwood CLI 1.1.0 not found at $DOGWOOD. Run: rustup toolchain install 1.97.1 && cargo +1.97.1 install --locked --root ~/policy-builder-deps dogwood-cli@1.1.0"
fi
if command -v kiro-cli >/dev/null 2>&1; then ok "$(kiro-cli --version 2>/dev/null | head -n 1)"; else
  MISSING=1; warn "Kiro CLI not found. Install it from https://kiro.dev/docs/cli/"; fi
if [[ -d "$HOME/.kiro/powers/installed/greenlight-for-agents" ]]; then ok "Greenlight power installed in Kiro"; else
  MISSING=1; warn "Greenlight is not installed in Kiro yet. Run the installer again and choose Kiro."; fi

info "3/6 Python dependencies and the Rust agent"
(cd "$HERE" && uv sync --quiet)
build_agent
ok "Agent built: $AGENT_BIN"
if [[ "$LOCAL_ONLY" == "1" ]]; then ok "Ready for ./run.sh --local and ./verify.sh --local"; exit 0; fi

info "4/6 AWS sign-in and the refund gateway stack"
require_cmd aws
aws_env
ARN="$(aws sts get-caller-identity --query Arn --output text 2>/dev/null)" \
  || die "No AWS credentials. Sign in (for example aws sso login --profile YOUR_PROFILE) and export AWS_PROFILE."
ACCOUNT="$(aws sts get-caller-identity --query Account --output text)"
export CDK_DEFAULT_ACCOUNT="$ACCOUNT"
ok "AWS sign-in: ${ARN##*/} in $REGION"
aws cloudformation describe-stacks --stack-name CDKToolkit --query 'Stacks[0].StackStatus' --output text >/dev/null 2>&1 \
  || die "CDK is not bootstrapped in $REGION. Run: cdk bootstrap aws://ACCOUNT_ID/$REGION"
if [[ "$YES" != "1" ]]; then
  read -r -p "Deploy stack $STACK (gateway, policy engine, Lambda, log delivery) in account $ACCOUNT, $REGION? [y/N] " a
  [[ "$a" == "y" || "$a" == "Y" ]] || die "Stopped, nothing deployed."
fi
cdk_run deploy "$STACK" --require-approval never >&2
gateway_env
ok "Gateway $GATEWAY_ID ready, policy engine $ENGINE_ID in LOG_ONLY mode"

info "5/6 Greenlight project folder and a few recorded calls"
mkdir -p "$PROJECT/docs"
cp "$HERE/docs/sop.md" "$PROJECT/docs/sop.md"
ok "Project folder $PROJECT (holds docs/sop.md; Greenlight saves its work in .greenlight/ there)"
"$HERE/run.sh" --seed
warn "Log delivery can take up to 15 minutes to start the first time. If Greenlight finds no calls, run ./run.sh --seed again later, or learn from docs/sop.md alone."

info "6/6 What you run yourself (Greenlight 'Add your first policies', Steps 3 to 6)"
cat <<EOF

Step 3, give your profile Greenlight's two policies (read and enforce). Print them:

  cd $GL_SKILL
  sh scripts/run aws.permissions policy --target-type agentcore \\
    --account $ACCOUNT --region $REGION \\
    --gateway-id $GATEWAY_ID \\
    --gateway-role $ROLE_ARN \\
    --policy-engine-id $ENGINE_ID --log-group $LOG_GROUP > ~/greenlight-policies.json

Then attach them to the role your profile signs in as (${ARN##*/} is the session; the role is the
part before it in: $ARN):

  jq .read ~/greenlight-policies.json > ~/greenlight-read.json
  jq .enforce ~/greenlight-policies.json > ~/greenlight-enforce.json
  aws iam put-role-policy --role-name YOUR_ROLE --policy-name greenlight-read --policy-document file://\$HOME/greenlight-read.json
  aws iam put-role-policy --role-name YOUR_ROLE --policy-name greenlight-enforce --policy-document file://\$HOME/greenlight-enforce.json

So Kiro always asks before approve and apply, add this to ~/.kiro/settings/permissions.yaml:

  rules:
    - capability: shell
      match:
        - "*scripts/run project.approval approve*"
        - "*scripts/run agentcore.deploy apply*"
        - "*scripts/run strands_box.deploy apply*"
        - "*scripts/run sample.new_agent deploy*"
      effect: ask

Steps 4 to 6, in a new terminal (never with --trust-all-tools, never /tools trust-all):

  cd $PROJECT && kiro-cli chat

and follow prompts.md in this demo folder. Then: ./run.sh and ./verify.sh
EOF
[[ "$MISSING" == "0" ]] || warn "Some Greenlight prerequisites are missing (NOTE lines above). Install them before Step 3."
ok "Setup complete."
