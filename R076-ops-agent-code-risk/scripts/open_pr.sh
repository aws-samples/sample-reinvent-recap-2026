#!/usr/bin/env bash
# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
# Drive the sample GitHub repo with the gh CLI.
#
#   scripts/open_pr.sh init    create the PRIVATE repo (if missing) and push the potion shop to main
#   scripts/open_pr.sh risky   branch restock-feature, apply pr-changes/risky.patch, open the PR
#   scripts/open_pr.sh fixed   apply pr-changes/fixed.patch on the same branch and push (the PR re-reviews)
set -euo pipefail
source "$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/lib.sh"
require_cmd gh git
gh_env

git_c() { git -C "$CLONE" "$@"; }

case "${1:-}" in
  init)
    load_state
    if gh repo view "$FULL_REPO" >/dev/null 2>&1; then
      # Only a repo this demo created may be reused (and later deleted by teardown.sh).
      [[ "$REPO_CREATED_BY_DEMO" == "$FULL_REPO" ]] \
        || die "$FULL_REPO already exists and this demo did not create it. Set another github_repo in config.yaml."
      ok "Repo $FULL_REPO exists (created by this demo)"
    else
      gh repo create "$FULL_REPO" --private --description "Sample for the R076 Ops Agent demo; not production code" >/dev/null
      save_state REPO_CREATED_BY_DEMO "$FULL_REPO"
      ok "Created PRIVATE repo $FULL_REPO"
    fi
    [[ "$(gh repo view "$FULL_REPO" --json visibility --jq .visibility)" == "PRIVATE" ]] \
      || die "$FULL_REPO is not private. Ops Agent only auto-reviews private repos; refusing to continue."
    rm -rf "$CLONE"
    if gh api "repos/$FULL_REPO/branches/main" >/dev/null 2>&1; then
      gh repo clone "$FULL_REPO" "$CLONE" -- -q
      ok "main is already on $FULL_REPO; cloned it to $CLONE"
      exit 0
    fi
    mkdir -p "$CLONE"
    cp -R "$HERE/sample-app/." "$CLONE/"
    # The line after "target_branch: main" is that override's review_depth.
    REVIEW_CFG="$CLONE/.aws-code-review.yaml"
    sed -i.bak "/target_branch: main/{n;s/review_depth: .*/review_depth: $REVIEW_DEPTH/;}" "$REVIEW_CFG"
    rm -f "$REVIEW_CFG.bak"
    # sed exits 0 even when nothing matched, so check the override line itself.
    grep -A1 'target_branch: main' "$REVIEW_CFG" | grep -qE "^[[:space:]]*review_depth: $REVIEW_DEPTH\$" \
      || die "Could not set review_depth: $REVIEW_DEPTH for main in $REVIEW_CFG; check its layout."
    git_c init -q -b main
    git_c add -A
    git_c commit -q -m "chore: initial commit"
    git_c remote add origin "https://github.com/$FULL_REPO.git"
    git_c push -q -u origin main
    ok "Pushed the potion shop to $FULL_REPO main (review depth for main: $REVIEW_DEPTH)"
    ;;
  risky)
    [[ -d "$CLONE/.git" ]] || die "Run scripts/open_pr.sh init first."
    git_c checkout -q -B "$PR_BRANCH" main
    git_c apply "$HERE/pr-changes/risky.patch"
    git_c commit -q -am "feat(restock): let get-potion write potions for restocking"
    git_c push -q -u origin "$PR_BRANCH"
    URL="$(gh pr create --repo "$FULL_REPO" --base main --head "$PR_BRANCH" \
      --title "feat(restock): let get-potion write potions for restocking" \
      --body "Adds the permissions the restock job needs.")"
    save_state PR_NUMBER "${URL##*/}"
    ok "Opened $URL"
    ;;
  fixed)
    [[ -d "$CLONE/.git" ]] || die "Run scripts/open_pr.sh init first."
    git_c checkout -q "$PR_BRANCH"
    git_c apply "$HERE/pr-changes/fixed.patch"
    git_c commit -q -am "fix(restock): scope permissions to the table and restore the alarm"
    git_c push -q origin "$PR_BRANCH"
    load_state
    ok "Pushed the fix to PR #$PR_NUMBER: https://github.com/$FULL_REPO/pull/$PR_NUMBER"
    ;;
  *) sed -n '4,8p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; exit 1 ;;
esac
