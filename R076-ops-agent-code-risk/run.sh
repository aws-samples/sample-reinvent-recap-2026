#!/usr/bin/env bash
# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
# R076 AWS Ops Agent code change risk analysis: catch a risky IAM change in a pull request.
#
#   ./run.sh --local-synth   synthesize both CDK apps and show what the risky patch changes (no account)
#   ./run.sh --real-aws      deploy the agent space + sample app, push the PRIVATE repo, open the risky PR,
#                            wait for the review (asks before creating anything; --yes skips the question)
#   ./run.sh --fix           push pr-changes/fixed.patch to the same PR and wait for the re-review
set -euo pipefail
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib.sh"

MODE="${1:-}"; YES="${2:-}"
usage() { sed -n '4,9p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; }

local_synth() {
  ensure_cdk
  info "Synthesizing the agent space app (cdk/)"
  cdk_agent_space synth --quiet >/dev/null
  ok "agent space template: AWS::DevOpsAgent::AgentSpace + AWS::DevOpsAgent::Association + 2 IAM roles"
  info "Synthesizing the potion shop (sample-app/)"
  cdk_app synth --quiet >/dev/null
  ok "potion shop template: Lambda + DynamoDB table + CloudWatch alarm"
  info "What the risky pull request changes (pr-changes/risky.patch):"
  grep -E '^[-+] ' "$HERE/pr-changes/risky.patch" | sed 's/^/    /'
}

wait_review() {
  load_state; gh_env
  info "Waiting for Ops Agent (static reviews take about 5 minutes, verification testing about 11)"
  r076 wait --repo "$FULL_REPO" --pr "$PR_NUMBER" --minutes "$WAIT_MINUTES" || warn "No finished review yet."
  r076 verify --space-id "$AGENT_SPACE_ID" --repo "$FULL_REPO" --pr "$PR_NUMBER" --login-pattern "$LOGIN_PATTERN" || true
  ok "PR: https://github.com/$FULL_REPO/pull/$PR_NUMBER"
}

real_aws() {
  ensure_cdk; aws_env; gh_env
  ID="$(aws sts get-caller-identity --query '[Account,Arn]' --output text)" || die "No AWS credentials."
  ACCT="${ID%%[[:space:]]*}"; ARN="${ID##*[[:space:]]}"
  # Never update a stack of the same name that this demo did not create.
  for s in "$SPACE_NAME" "$APP_STACK"; do
    [[ "$(stack_state "$s")" != "foreign" ]] \
      || die "Stack $s exists without the tag demo=$DEMO_TAG, so it is not this demo's. Set another name in config.yaml."
  done
  info "This creates, in account $ACCT, $REGION as ${ARN##*/}:"
  log "    stack $SPACE_NAME: agent space, operator app, AWS association, roles $SPACE_NAME-agent-role and -operator-role"
  log "    stack $APP_STACK: Lambda $PREFIX-get-potion, table $PREFIX-potions, alarm $PREFIX-get-potion-errors"
  log "    GitHub: PRIVATE repo $FULL_REPO and one pull request"
  if [[ "$YES" != "--yes" ]]; then
    read -r -p "Continue? [y/N] " a; [[ "$a" == "y" || "$a" == "Y" ]] || die "Stopped, nothing created."
  fi

  # Without --yes, CDK shows the IAM changes and asks before it creates the roles (its default).
  APPROVAL=broadening; [[ "$YES" == "--yes" ]] && APPROVAL=never

  info "1/5 Deploying the agent space"
  cdk_agent_space deploy "$SPACE_NAME" --require-approval "$APPROVAL" --outputs-file "$CDK_OUT/space-outputs.json" >&2
  AGENT_SPACE_ID="$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))[sys.argv[2]]["AgentSpaceId"])' \
    "$CDK_OUT/space-outputs.json" "$SPACE_NAME")"
  save_state AGENT_SPACE_ID "$AGENT_SPACE_ID"
  ok "Agent space $AGENT_SPACE_ID"

  info "2/5 Deploying the potion shop"
  cdk_app deploy "$APP_STACK" --require-approval "$APPROVAL" >&2
  ok "Stack $APP_STACK deployed"

  info "3/5 Pushing the sample repo"
  "$HERE/scripts/open_pr.sh" init

  info "4/5 Is $FULL_REPO connected to the agent space? (console-only step, see README)"
  if ! r076 linked --space-id "$AGENT_SPACE_ID" --owner "$GH_OWNER" --repo "$GH_REPO"; then
    warn "Connect it in the Ops Agent console (README, 'Connect GitHub'), then run: ./run.sh --real-aws --yes"
    warn "Console: https://$REGION.console.aws.amazon.com/aidevops/home?region=$REGION"
    exit 2
  fi

  info "5/5 Opening the risky pull request"
  load_state
  if [[ -z "$PR_NUMBER" ]]; then "$HERE/scripts/open_pr.sh" risky; fi
  wait_review
}

case "$MODE" in
  --local-synth) local_synth ;;
  --real-aws) real_aws ;;
  --fix) aws_env; "$HERE/scripts/open_pr.sh" fixed; wait_review ;;
  -h|--help) usage ;;
  *) usage; exit 1 ;;
esac
