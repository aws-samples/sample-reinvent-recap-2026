# R076 AWS Ops Agent code change risk analysis: demo script

**Length:** 6 minutes live (30 minutes setup beforehand)   **Audience:** app developers, platform and DevOps teams, security   **Format:** live demo, booth, workshop

## The point (say this first)

Ops Agent reviews every pull request in a connected private repo against your real AWS account. You will see it put an inline comment on a wildcard IAM permission and a deleted alarm before anyone merges or deploys.

## Before you present

### What must be running or signed in

| Need | Check with | Expected |
|---|---|---|
| AWS signed in | `aws sts get-caller-identity` | Your account ID |
| Ops Agent Region | `echo $AWS_REGION` | A supported Region, e.g. us-west-2 |
| GitHub signed in | `gh auth status` | Logged in, scopes include `repo` and `delete_repo` |
| Tools | `node --version`, `uv --version` | Node 20+, uv installed |
| GitHub connected to the agent space | `./run.sh --real-aws --yes` | It gets past step 4/5 (`LINKED ...`) |

### Setup (do this 30 minutes before, not on stage)

1. `export AWS_PROFILE=YOUR_PROFILE AWS_REGION=YOUR_AWS_REGION`, then `./setup.sh`. It ends with `Setup complete.`
2. `./run.sh --real-aws`. It deploys both stacks, pushes the private repo, and stops with exit 2 the first time.
3. Connect the repo in the console (README, "Connect GitHub"). Use `branch_review_depth: static-analysis` for a live slot, so the review takes about 5 minutes.
4. `./run.sh --real-aws --yes` opens the PR and waits. Do this before the talk, so the comments are already there when you go on stage.
5. Run `./verify.sh`. It should end with `Verification passed.`

### Screen layout

A terminal in `R076-ops-agent-code-risk/` at a large font, the PR's **Files changed** tab in a browser, and `sample-app/sample_app/stack.py` open in an editor.

## The demo

| Time | Step | Say | Run | You should see |
|---|---|---|---|---|
| 0:00 | Hook | "Ever approved a PR at 5:58 pm on a Friday because the diff looked small?" | | |
| 0:30 | The app | "One Lambda, one table, read-only, with an alarm." | show `stack.py` | `grant_read_data`, `cloudwatch.Alarm` |
| 1:00 | The PR | "The restock feature needs write access. Quick unblock." | `grep -E '^[-+] ' pr-changes/risky.patch` | `dynamodb:*` on `*` added, alarm removed |
| 1:45 | The review | "Nobody asked Ops Agent. It reviewed this on its own." | open the PR's Files changed tab | Inline comments on `stack.py` |
| 3:00 | The click | "It can also read the account (alarms, IAM, resource config, read-only), so a deleted alarm is a production risk, not just a red line in a diff." | `./verify.sh` | `PASS agent space ... exists`, `PASS N Ops Agent comment(s)` |
| 4:00 | The fix | "Scope it to the one table, keep the alarm." | `./run.sh --fix` | `still cooking...` lines, then a new status |
| 5:30 | Land small | "The agent read the YAML from main, so this PR couldn't downgrade its own review. Sneaky PRs: denied." | `cat sample-app/.aws-code-review.yaml` | `target_branch: main` override |

## Talking points

* The finding arrives where the developer already is, as an inline PR comment, before merge or deploy.
* The review uses read-only context from the associated AWS account (alarms, IAM, resource config). It does not read DynamoDB items, secrets or log events.
* Depth per branch: static analysis is about 5 minutes, verification testing about 11 minutes and builds and tests the change.
* Plan for it: reviews are free until 2 February 2027, then $0.0083 per agent-second. Auto reviews run on private repos only.

## Reset between runs

`./teardown.sh --yes`, then `./run.sh --real-aws --yes`. The repo is recreated with the same name; you may need to re-select it in the console GitHub connection, because a new repo has a new ID.

## Teardown (after the event)

`./teardown.sh`. It deletes the GitHub repo, both stacks and the log group, then prints a GONE line per resource. Left running, the stacks cost close to nothing (pay-per-request table, idle Lambda). Remove the account-level GitHub registration in the console if you no longer need it.

## If something goes wrong

| Symptom | Likely cause | Fix |
|---|---|---|
| `NOT LINKED ...`, exit 2 | Repo not connected to the agent space | Console steps in the README |
| `review status: not started` for over 10 minutes | Auto trigger change review off, or the repo is public | Check the Code Review and Automated Testing section; `gh repo view --json visibility` |
| `FAIL 0 Ops Agent comment(s)` though the PR has comments | The app's login does not match the pattern | Set `agent_login_pattern` in `config.yaml` |
| `Cloud assembly schema version mismatch` | An older global `cdk` was used | Run through the scripts, which use the pinned CLI |

## Questions you may get

* Can it block a merge? Yes. Make `aws-devops-agent/code-change-risk-analysis` a required status check; it fails only on BLOCK. ([Reviewing code changes](https://docs.aws.amazon.com/devopsagent/latest/userguide/code-change-risk-analysis-reviewing-code-changes.html))
* GitLab? Yes, the same capability exists for GitLab merge requests.
* Public repos? No automatic reviews, but you can request a review in Ops Agent chat.
