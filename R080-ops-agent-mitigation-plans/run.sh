#!/usr/bin/env bash
# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
# The guided demo, after ./setup.sh: fault, investigation and plan in the web app, then verify.
#   ./run.sh [--profile NAME] [--region NAME] [--config FILE]
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib.sh
source "$HERE/lib.sh"
parse_common_flags "$@"
reject_extra_args
load_config
use_real_aws

pause() { read -r -p "$1 (press Enter) " _; }

info "Step 1. The healthy state"
"$HERE/scripts/show_queue_depth.sh" before

info "Step 2. Break it"
"$HERE/scripts/inject_fault.sh"

info "Step 3. Investigate in the Ops Agent web app"
py space status --name "$SPACE" --region "$REGION" || true
cat <<EOF

  Open the web app URL above (or the Ops Agent console > $SPACE > Operator access).
  Paste prompt 1 from prompts.md to start the investigation from alarm $ALARM_NAME.
EOF
pause "When the investigation shows a root cause"

info "Step 4. Mitigation plan, approved one stage at a time"
cat <<EOF

  Mitigation plan tab > Start mitigation in chat (prompt 2 in prompts.md).
  Approve each stage card with Allow. Expect:
    * a manual-step card for lambda update-function-configuration (the elevated role
      does not allow it). The command is text the agent wrote, and you run it with YOUR
      credentials. Read it first. Run it only if it changes RECIPE_VERSION on $FUNCTION_NAME
      in $REGION and nothing else. If it does anything else, do not run it.
      Then run it in a second terminal and choose Mark as done.
    * an agent-run stage: sqs:StartMessageMoveTask from $DLQ_NAME back to $QUEUE_NAME.
EOF
pause "When the agent's summary says the plan completed"

info "Step 5. Before and after"
cat "$DEPTH_LOG"
"$HERE/verify.sh"
