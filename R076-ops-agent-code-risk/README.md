# R076 AWS Ops Agent code change risk analysis: catch a risky IAM change in a pull request

This is sample code, for non-production usage. You should work with your security and legal teams to meet your organizational security, regulatory and compliance requirements before deployment.

**Status: Built, live run blocked: the GitHub connection is console-only and none exists in the test account.** Everything scriptable was run in us-west-2 on 8 December 2026: both stacks deployed, the private repo was created and pushed, then everything was torn down. The pull request review itself has not been seen yet, because connecting GitHub to Ops Agent needs a console sign-in and a GitHub App install that only a person can do (see "Connect GitHub").

<p align="center"><a href="video/r076-ops-agent-code-risk.mp4"><img src="video/r076-ops-agent-code-risk-poster.jpg" alt="Play the R076 video: AWS Ops Agent code change risk analysis: catch a risky IAM change in a pull request (67 s, no sound)" width="480"></a></p>

**Video:** [r076-ops-agent-code-risk.mp4](video/r076-ops-agent-code-risk.mp4), 67 seconds, no sound. GitHub offers it as a download; open it in any video player. Scenes and sources: [video/README.md](video/README.md).

> **Quick start**
>
> * **Shows:** AWS Ops Agent code change risk analysis posting inline review comments on a pull request that adds `dynamodb:*` on `*` and deletes an alarm.
> * **Needs:** uv and Node 20+ for local synth; live AWS also needs an AWS sign-in, a `gh` sign-in, a CDK bootstrap and GitHub connected in the Ops Agent console ([Connect GitHub](#connect-github-console-only-once-per-account)).
> * **Run:** `./setup.sh --local-only && ./run.sh --local-synth` synthesizes both CDK apps and prints the risky diff (no account). Live AWS: `./setup.sh && ./run.sh --real-aws`; Region comes from `region:` in `config.yaml` (default us-west-2), not from `AWS_REGION`.
> * **PASS looks like:** `PASS potion shop template: Lambda + DynamoDB table + CloudWatch alarm` (local synth); `Verification passed.` from `./verify.sh` (live AWS).
> * **Teardown:** `./teardown.sh` removes what this demo created; `./teardown.sh --check` lists what is left and deletes nothing.
> * **More:** [Run it](#run-it-5-minutes-once-github-is-connected), [How it works](#how-it-works), [Cost and permissions](#cost-and-permissions), [Things to know](#things-to-know)

A small potion shop (one Lambda that reads one DynamoDB table, plus an error alarm) lives in a private GitHub repo. A pull request "lets get-potion write potions for restocking": it adds `dynamodb:*` on `*` and quietly deletes the error alarm. AWS Ops Agent code change risk analysis reviews the pull request on its own and posts inline comments on the changed lines, before anything is merged or deployed. You then push the fix to the same PR and the next review no longer reports those findings.

| Mode | Command | Needs | What you see |
|---|---|---|---|
| Local synth | `./run.sh --local-synth` | uv, Node 20+ | Both CDK apps synthesize; the risky diff is printed. No account, $0 |
| Real AWS | `./run.sh --real-aws` | AWS sign-in, `gh` sign-in, GitHub connected in the Ops Agent console | Agent space + sample app deployed, private repo, a PR with Ops Agent inline comments |

AWS Emulator is not used by this demo.

## Run it (5 minutes once GitHub is connected)

```bash
git clone https://github.com/aws-samples/sample-reinvent-recap-2026.git
cd sample-reinvent-recap-2026/R076-ops-agent-code-risk
export AWS_PROFILE=YOUR_PROFILE   # the Region is region: in config.yaml (default us-west-2, an Ops Agent Region); AWS_REGION is overridden
./setup.sh                 # checks tools and sign-ins, writes config.yaml, installs deps and a pinned CDK CLI
./verify.sh --local        # offline gates + cdk synth
./run.sh --real-aws        # asks first, then CDK shows the IAM changes and asks again; deploys, pushes the repo, stops with exit 2 until GitHub is connected
#   ...connect the repo in the console (next section), then:
./run.sh --real-aws --yes  # no questions (--yes also skips the CDK IAM approval); opens the risky PR and waits (static ~5 min, verification ~11 min)
./verify.sh                # PASS needs the agent space and at least one Ops Agent comment on the PR
./run.sh --fix             # pushes pr-changes/fixed.patch to the same PR, waits for the re-review
./teardown.sh              # deletes the repo, both stacks, the log group, and proves nothing is left (--check only reports)
```

## Connect GitHub (console only, once per account)

GitHub is registered at the AWS account level with the AWS DevOps Agent GitHub App. The API has no GitHub option for `RegisterService` (botocore 1.44.20 lists gitlab, pagerduty, MCP servers and others, not github), and the docs describe the registration as a console flow (IAM action `aidevops:InitiateServiceRegistration`). A personal access token registration does not deliver webhooks, so automatic PR reviews do not run with it.

1. Run `./run.sh --real-aws` first so the agent space and the private repo exist.
2. Open the Ops Agent console in your Region (`https://YOUR_AWS_REGION.console.aws.amazon.com/aidevops/home`), open agent space `r076-ops-agent-space`, **Capabilities** tab, **Pipeline**, **Add**, **GitHub**.
3. If GitHub is not registered yet, choose **App registration** and install the AWS DevOps Agent GitHub App on your GitHub account, giving it access to `sample-r076-ops-agent-code-risk`.
4. Select the registration, select the repo, choose **Add**.
5. In **Code Review and Automated Testing**, keep **Auto trigger change review** on for the repo. Turn on **Automatic verification testing** only if you set `branch_review_depth: verification-testing`. Choose **Save**.
6. `./run.sh --real-aws --yes` now finds the association (`ListAssociations` with `filterServiceTypes=github`) and opens the PR.

## How it works

| Piece | Created by | Why |
|---|---|---|
| Stack `r076-ops-agent-space` | `cdk/` (Python CDK) | `AWS::DevOpsAgent::AgentSpace` with an IAM operator app, an `AWS::DevOpsAgent::Association` (`serviceId: aws`, `accountType: monitor`), roles `r076-ops-agent-space-agent-role` (`AIDevOpsAgentAccessPolicy`) and `-operator-role` (`AIDevOpsOperatorAppAccessPolicy`). Both trust only `aidevops.amazonaws.com` with `aws:SourceAccount` and `aws:SourceArn` conditions. Same shape as Part 1 of the Ops Agent CDK guide. `AIDevOpsAgentAccessPolicy` gives the agent role read access across the whole account, not only these stacks |
| Stack `r076-sample-app` | `sample-app/` (Python CDK) | Lambda `r076-get-potion` (no function URL), table `r076-potions`, alarm `r076-get-potion-errors`, log group with 1-day retention |
| Private repo `sample-r076-ops-agent-code-risk` | `scripts/open_pr.sh init` | `sample-app/` plus `.aws-code-review.yaml`. Automatic reviews only trigger on private repos |
| PR from `restock-feature` | `scripts/open_pr.sh risky` | `pr-changes/risky.patch`: adds `dynamodb:*` on `*`, deletes the alarm |
| Fix commit | `scripts/open_pr.sh fixed` | `pr-changes/fixed.patch`: back to `grant_read_data` on the one table, alarm restored |

`.aws-code-review.yaml` sets `static-analysis` by default and an override for `target_branch: main`. Ops Agent reads the file from the **target** branch, so a PR cannot change its own depth. The override's depth comes from `branch_review_depth` in `config.yaml` (default `static-analysis`, the faster and cheaper one for a live demo).

`run.sh` waits on the commit status `aws-devops-agent/code-change-risk-analysis` (it fails only when the recommended action is BLOCK). `verify.sh` reads `gh pr view N --json comments,reviews` plus the inline review comments (`gh api repos/O/R/pulls/N/comments`), because the docs say findings are inline comments and there is no summary comment. It cannot assert the wording; findings are nondeterministic, which is why the risky change is blunt.

## Cost and permissions

* **Cost:** reviews are $0 through 2 February 2027. After that, $0.0083 per agent-second; the pricing page's examples are $0.43 for a 2-minute static review and $2.36 for a 9 min 23 s review with verification testing. The sample app is pay-per-request and costs well under $0.05. No hourly agent-space charge was found on the pricing page (UNVERIFIED that there is none). Teardown leaves nothing running; CDK asset files stay in the account's CDK bootstrap bucket, as with any CDK deploy.
* **Permissions** (the demo ran with an administrator role; this list was not tested as a least-privilege policy):
  * `aidevops:CreateAgentSpace`, `GetAgentSpace`, `DeleteAgentSpace`, `ListAgentSpaces`, `TagResource`, `EnableOperatorApp`, `DisableOperatorApp`, `AssociateService`, `DisassociateService`, `ListAssociations`, and `iam:PassRole` with `iam:PassedToService = aidevops.amazonaws.com`
  * Console GitHub connection: `aidevops:InitiateServiceRegistration` and `aidevops:SearchServiceAccessibleResource`
  * `iam:CreateRole`, `DeleteRole`, `GetRole`, `AttachRolePolicy`, `DetachRolePolicy`, `PutRolePolicy`, `DeleteRolePolicy` on `r076-*` roles and the CDK-generated Lambda role
  * `cloudformation:*` on stacks `r076-*`, or `sts:AssumeRole` on the `cdk-hnb659fds-*` bootstrap roles (a one-time `cdk bootstrap` is needed)
  * `lambda:CreateFunction`, `DeleteFunction`, `GetFunction`; `dynamodb:CreateTable`, `DeleteTable`, `DescribeTable`; `cloudwatch:PutMetricAlarm`, `DeleteAlarms`, `DescribeAlarms`; `logs:CreateLogGroup`, `DeleteLogGroup`, `DescribeLogGroups`, `PutRetentionPolicy`
  * GitHub: a `gh` token with `repo` (and `delete_repo` for teardown)

## Things to know

* **Regions:** Ops Agent is in 16 Regions including us-east-1, us-east-2 and us-west-2 ([Supported Regions](https://docs.aws.amazon.com/devopsagent/latest/userguide/about-aws-devops-agent-supported-regions.html), fetched 2026-12-08).
* **AWS CLI:** AWS CLI 2.33.6 has no `devops-agent` command. The demo uses boto3 1.44.20 (service `devops-agent`, endpoint prefix `aidevops`) for `GetAgentSpace` and `ListAssociations`. The newest AWS CLI v2 that adds the command was not checked (UNVERIFIED).
* **CDK CLI:** aws-cdk-lib 2.278.0 writes cloud assembly schema 55, which needs CDK CLI 2.1149.0 or later. `setup.sh` installs that version into `~/.cache/sample-reinvent-recap-2026/r076-cdk-cli`; teardown removes it.
* **Names are checked.** `agent_space_name` and `name_prefix` must start with `r076`, and `work_dir` must stay under `~/.cache/sample-reinvent-recap-2026/`. `run.sh` refuses to update, and `teardown.sh` refuses to delete, a stack without the tag `demo=r076-ops-agent-code-risk`.
* **Teardown deletes only a repo this demo created.** `open_pr.sh init` records it in the state file and refuses to reuse an existing repo it did not create. If teardown keeps a repo (for example one made by an older run), it prints the `gh repo delete` command to run by hand. `github_repo` must start with `sample-`.
* **Public repos are not auto-reviewed.** `open_pr.sh` refuses to continue if the repo is not PRIVATE.
* **Ops Agent's GitHub login** is UNVERIFIED. `verify.sh` matches `(?i)(devops-agent|ops-agent)`; change `agent_login_pattern` in `config.yaml` once you see the real one.
* **Re-reviews:** a push to the PR is reviewed incrementally, and findings that still apply are carried forward. Findings you declined in a reply ("won't fix") are not posted again.
* **The GitHub registration and App install stay** after teardown. They are account-level; remove them in the Ops Agent console and in GitHub settings if you no longer want them.
* The review reads repo content, including README files, and can act on instructions in it. Connect only repos you trust. With `verification-testing` the agent builds and runs the PR's code; the docs recommend a VPC-connected Release Management environment to restrict its outbound network access.
* **Teardown with the console GitHub connection** was not tested: the connection is added outside the stack. If deleting stack `r076-ops-agent-space` fails on it, remove the GitHub association in the console (agent space, **Capabilities**, **Pipeline**), then run `./teardown.sh` again.

Sources, fetched 2026-12-08: [Reviewing code changes](https://docs.aws.amazon.com/devopsagent/latest/userguide/code-change-risk-analysis-reviewing-code-changes.html), [Connecting GitHub](https://docs.aws.amazon.com/devopsagent/latest/userguide/connecting-to-cicd-pipelines-connecting-github.html), [Getting started using AWS CDK](https://docs.aws.amazon.com/devopsagent/latest/userguide/getting-started-with-aws-devops-agent-getting-started-with-aws-devops-agent-using-aws-cdk.html), [aws-samples/sample-aws-devops-agent-cdk](https://github.com/aws-samples/sample-aws-devops-agent-cdk), [pricing](https://aws.amazon.com/devops-agent/pricing/), [service authorization reference](https://docs.aws.amazon.com/service-authorization/latest/reference/list_awsdevopsagentservice.html).

## Files

| File | Purpose |
|---|---|
| `setup.sh` | Prerequisite checks, `config.yaml`, `uv sync`, pinned CDK CLI |
| `run.sh` | `--local-synth`, `--real-aws [--yes]`, `--fix` |
| `verify.sh` | `--local`: gates + synth. Default: also the agent space and the Ops Agent comments |
| `teardown.sh` | Deletes everything and prints a GONE/LEFT/KEPT line per resource. `--check` reports only; `--all --yes` runs with no prompts, for scripted cleanup |
| `cdk/` | Agent space stack |
| `sample-app/` | The potion shop CDK app, pushed as the sample repo |
| `pr-changes/risky.patch`, `fixed.patch` | The PR and its fix |
| `scripts/open_pr.sh` | `init`, `risky`, `fixed` with the gh CLI |
| `src/r076/` | `checks.py` (pure decision logic), `cli.py` (boto3 + gh calls) |
| `tests/` | Checks with stubbed JSON, CDK template assertions for both patches, and teardown against stub `aws`/`gh` |
| `demo-script.md` | Presenter guide |

## License

This sample is licensed under the MIT-0 License. See the [LICENSE](LICENSE) file.
