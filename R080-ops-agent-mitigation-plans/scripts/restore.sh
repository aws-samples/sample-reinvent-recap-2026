#!/usr/bin/env bash
# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
# Reset between runs with YOUR credentials (not the agent's): good recipe back, DLQ purged, log cleared.
#   scripts/restore.sh [--yes]
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=../lib.sh
source "$HERE/lib.sh"
parse_common_flags "$@"
reject_extra_args
load_config
use_real_aws

confirm "Set RECIPE_VERSION=v2 and purge $DLQ_NAME (deletes the messages in it)?" || die "Cancelled."
set_recipe v2
aws sqs purge-queue --queue-url "$(queue_url "$DLQ_NAME")"
rm -f "$DEPTH_LOG"
log "Purge can take up to 60 seconds to finish."
ok "Restored. The alarm returns to OK within a few minutes."
