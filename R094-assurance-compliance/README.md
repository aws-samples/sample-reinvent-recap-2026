# R094 AWS Assurance: from sample resources with gaps to ranked findings

> This is sample code, for non-production usage. You should work with your security and legal
> teams to meet your organizational security, regulatory and compliance requirements before
> deployment.

**Status: Built, live run blocked: AWS credentials for the build account were not available (the sign-in had expired) on 8 December 2026, so nothing was created in AWS.** The offline checks pass: ruff, `mypy --strict`, 53 pytest tests (the AWS Assurance calls are checked against the botocore 1.44.20 model with a stubbed client), `bash -n`, and `cdk synth` for both the gap and the fixed stack. The AWS Emulator isn't used.

<p align="center"><a href="video/r094-assurance-compliance.mp4"><img src="video/r094-assurance-compliance-poster.jpg" alt="Play the R094 video: AWS Assurance: from sample resources with gaps to ranked findings (65 s, no sound)" width="480"></a></p>

**Video:** [r094-assurance-compliance.mp4](video/r094-assurance-compliance.mp4), 65 seconds, no sound. GitHub offers it as a download; open it in any video player. Scenes and sources: [video/README.md](video/README.md).

> **Quick start**
>
> * **Shows:** AWS Assurance assessing three sample resources against a three-control custom framework, ranking the findings, and closing one finding after a CDK fix.
> * **Needs:** uv, Node.js 20+, AWS CLI v2; live AWS also needs a signed-in AWS session with [`docs/operator-policy.json`](docs/operator-policy.json) and CDK bootstrapped in the Region.
> * **Run:** `./verify.sh --local` runs the offline checks and `cdk synth` (no account). Live AWS: `./setup.sh`, `./run.sh --prepare` about an hour before (discovery can take up to an hour), then `./run.sh` (same as `./run.sh --real-aws`; asks before creating anything); Region defaults to us-west-2; override with `region:` in `config.yaml` (no `--region` flag). About 6 APUs, USD 0.60 (see [Cost](#cost)).
> * **PASS looks like:** `PASS Local verification passed.` (offline); `VERDICT: WORKING` from `./run.sh`, then `PASS Verification passed.` from `./verify.sh` (live AWS).
> * **Teardown:** `./teardown.sh` removes what this demo created and ends with `PASS Nothing left.` (this teardown has no `--check` flag; `--yes` skips the question).
> * **More:** [Run it](#run-it-about-5-minutes-once-prepared), [Prerequisites](#prerequisites), [Cost](#cost), [Teardown](#teardown), [Things to know](#things-to-know)

AWS Assurance (GA 1 December 2026) discovers the resources in your account, assesses them against the controls of a compliance framework, and turns every gap into a remediation task with a priority and steps to fix it. This demo deploys three small resources with common gaps, has Assurance assess them, fixes one gap in CDK, assesses again, and shows that finding close.

| Sample resource | Gap | Control that should catch it |
|---|---|---|
| S3 bucket | no server access logging, versioning off | `LOG-1` S3 buckets record who accessed them |
| Security group `r094-open-sg`, attached to nothing | allows SSH (TCP 22) from `10.0.0.0/8` | `NET-1` No security group allows SSH |
| SNS topic `r094-alerts` | no KMS key | `ENC-1` SNS topics are encrypted at rest |

The fix (`cdk deploy -c fix=true`) replaces the SSH rule with one HTTPS rule from the VPC's own range. The other two gaps stay, so the second assessment still has findings and only one closes.

## Run it (about 5 minutes once prepared)

```bash
git clone https://github.com/aws-samples/sample-reinvent-recap-2026.git
cd sample-reinvent-recap-2026/R094-assurance-compliance
./verify.sh --local          # offline: ruff, mypy --strict, pytest, bash -n, cdk synth. Ends "Local verification passed."
./setup.sh                   # checks tools, AWS sign-in and CDK bootstrap; writes config.yaml (set profile: YOUR_PROFILE)
./run.sh --prepare           # an hour before: stack, environment, framework, project, waits for discovery. Enabling schedules a daily assessment of about 3 APUs.
./run.sh                     # same as ./run.sh --real-aws: assess, fix, assess again, diff. About 6 APUs.
./verify.sh                  # the pass/fail check on what run.sh saved
./teardown.sh                # removes everything and proves nothing is left
```

`./run.sh` is built to print this shape (expected output; this has **not** run live, see Status):

```
=== before: assessment <id> ===
Control status:
  NET-1  NEEDS_ATTENTION  NET-1-R1   not_met
  LOG-1  NEEDS_ATTENTION  LOG-1-R1   not_met
  ENC-1  NEEDS_ATTENTION  ENC-1-R1   not_met
Findings, ranked (3 open):
  #1 [HIGH] NET-1 ...
      resource: sg-0...
      remediation: ...
...
=== Findings diff (before fix -> after fix) ===
  CLOSED     [HIGH] NET-1 ...
  NOW MET    NET-1-R1
  STILL OPEN [MEDIUM] LOG-1 ...
  STILL OPEN [LOW] ENC-1 ...
  resolved after the fix: NET-1 ...
VERDICT: WORKING
```

The priorities and task titles come from Assurance; the ones above are placeholders.

## How it works

1. **CDK stack** `r094-assurance-gaps` (`cdk/gaps_stack.py`): the bucket, a VPC with no subnets and no internet gateway, a VPC flow log to the bucket (prefix `vpc-flow-logs/`; the VPC has no network interfaces, so nothing is written), the security group, the topic. No instances, users, roles or functions.
2. **Environment** (`CreateEnvironment`): scope `SINGLE_ACCOUNT`, `regions: [us-west-2]`. Assurance creates the service-linked role `AWSServiceRoleForAssurance` and its own AWS Config service-linked recorder.
3. **Custom framework** (`CreateFramework`, `CreateControlGroup`, `CreateControl` x3, `PublishFramework`): three `automated-scan` controls, each with one requirement and one control intent (`networkIngressConfiguration`, `auditLoggingConfiguration`, `storageEncryptionConfiguration`).
4. **Project** (`CreateProject`) with the resource filter `tag:aws:cloudformation:stack-name=r094-assurance-gaps region:us-west-2 -region:global`, so only the stack's resources are governed. The script polls `ListDiscoveredResources` until the bucket, group and topic are in scope.
5. **Enable** (`EnableFramework`, `assessmentMode: SCHEDULED`), then **assess** (`StartAssessment` for the whole framework, polled with `ListAssessments`). If an assessment is already in progress, the script joins it instead of paying for a second one.
6. **Findings**: `ListTasks` + `GetTask` give each remediation task, its priority and its remediation text; `GetControlStatus` gives each requirement's status and the evaluator's rationale. Open tasks are ranked HIGH, MEDIUM, LOW.
7. **Fix and reassess**, then `report` compares task IDs and requirement statuses.

Why a custom framework and not SOC 2 or NIST 800-53: billing is per control assessed. A managed framework has dozens to hundreds of controls, so one assessment of it would cost many times this demo's whole budget. Three controls over three resources is the smallest scope that still shows all three gaps.

## Prerequisites

* An AWS account you can experiment in, in one of the five Assurance Regions: us-east-1, us-west-2, ap-southeast-2, ap-northeast-1, eu-west-1. Default `us-west-2`.
* A sign-in that holds [`docs/operator-policy.json`](docs/operator-policy.json) (replace `REGION` and `ACCOUNT_ID`; it covers the service-linked role the setup creates), and CDK bootstrapped in the Region. If you change `stack_name` in `config.yaml`, also replace `r094-assurance-gaps` in the policy's `CloudFormationDescribeDemoAndBootstrapStacks` and `TeardownEmptyTheSampleBucket` statements; otherwise those calls are denied.
* `uv`, Node.js 20+, AWS CLI v2. The demo installs CDK CLI 2.1149.0 into `~/.cache/sample-reinvent-recap-2026/r094-cdk-cli`.
* AWS CLI 2.33.6 has no `assurance` commands, so the Assurance calls use boto3 1.44.20 from `pyproject.toml`. UNVERIFIED: the first CLI v2 version with `aws assurance`.

## Cost

* Pricing formula, from the [pricing page](https://aws.amazon.com/assurance/pricing/) (fetched 2026-12-08): monthly APUs = controls x assessments x (governed resources / 100). 1 APU = 1 assessment of 1 control across 100 resources.
* This demo: 3 controls x 2 assessments x 1 batch = **about 6 APUs, USD 0.60** at USD 0.10 per APU. Enabling the framework in `SCHEDULED` (daily) mode schedules a daily assessment that AWS docs say begins without further action, so `./run.sh --prepare` can trigger about 3 APUs, and each day until teardown adds about 3 more. The script joins an assessment already in progress instead of starting a second one.
* UNVERIFIED: the USD 0.10 per APU rate and the 60-day free trial come from the recap slide; the fetched pricing page text shows the formula but not the rate. Evidence storage has a monthly fee whose rate was not shown either.
* Creating an environment is free, and Assurance's AWS Config recorder carries no AWS Config charges (AWS docs). The sample resources cost nothing while idle (an empty bucket, an unused group, a topic).

## Least-privilege permissions

For the person running the demo. The same list, scoped to the demo's names and to environments tagged `r094-demo=assurance`, is in [`docs/operator-policy.json`](docs/operator-policy.json) (resource `*` only where the action has no resource type). UNVERIFIED: the policy has not been validated with `aws accessanalyzer validate-policy --policy-type IDENTITY_POLICY` and has not been exercised against a live run; if a call is denied, CloudTrail names the missing action.

* AWS Assurance: `ListEnvironments`, `CreateEnvironment`, `TagResource`, `ListTagsForResource`, `GetEnvironment`, `ListFrameworks`, `CreateFramework`, `CreateControlGroup`, `CreateControl`, `GetControl` (a rerun compares an existing control with the code), `PublishFramework`, `CreateProject`, `ListDiscoveredResources`, `ListEnabledFrameworks`, `EnableFramework`, `StartAssessment`, `ListAssessments`, `ListTasks`, `GetTask`, `GetControlStatus`, `DisableFramework`, `DeleteFramework`, `DeleteProject`, `DeleteEnvironment`.
* Dependent actions of `CreateEnvironment`: `iam:CreateServiceLinkedRole` (condition `iam:AWSServiceName = assurance.amazonaws.com`), `organizations:DescribeOrganization`, `organizations:ListAWSServiceAccessForOrganization`.
* Teardown of the service-linked role: `iam:GetRole`, `iam:DeleteServiceLinkedRole`, `iam:GetServiceLinkedRoleDeletionStatus`.
* CDK: `sts:AssumeRole` on the `cdk-*` bootstrap roles (they hold the S3, EC2, SNS and CloudFormation permissions).
* Teardown empties the sample bucket: `s3:ListBucket` and `s3:DeleteObject` on `r094-assurance-gaps-*`. That pattern matches any bucket in the account with this prefix, so do not keep other buckets under it. The scripts only empty the bucket named by a stack tagged `r094-demo=assurance`.
* UNVERIFIED: `DeleteEnvironment` also needs `sso:DeleteApplication` if the environment uses IAM Identity Center (AWS docs, deleting an environment). Whether a `SINGLE_ACCOUNT` environment created by this script gets an Identity Center application was not seen, so the policy does not include it. If teardown is denied on that action, add it.
* Sweep (read only): `cloudformation:DescribeStacks`, `s3:ListAllMyBuckets`, `ec2:DescribeSecurityGroups`, `ec2:DescribeVpcs`, `sns:ListTopics`, `iam:ListRoles`, `config:DescribeConfigurationRecorders`.

Action names are from [Actions defined by AWS Assurance](https://docs.aws.amazon.com/assurance/latest/userguide/security-iam-actions.html), fetched 2026-12-08.

## Teardown

`./teardown.sh` first checks that the environment and the CloudFormation stack carry the tag `r094-demo=assurance` (the demo sets it at creation) and refuses to delete either if it does not; `./run.sh` likewise refuses to deploy over an untagged stack of the same name. After a clean sweep it removes the local `.r094-state/state.json`. It then empties the sample bucket (the flow log destination) before `cdk destroy`. It also disables the framework in the project (that deletes its assessments and tasks), deletes the custom framework, the project and the environment (Assurance then deletes the evidence, the discovery results and its Config recorder in the background), runs `cdk destroy`, and deletes `AWSServiceRoleForAssurance` only if the demo created it and no environment is left in any Assurance Region. It then sweeps: stack, buckets `r094-assurance-gaps-*`, the group, the VPC, the topic, IAM roles `r094-*`, Assurance environments `r094*`, the Assurance Config recorder and the service-linked role. The demo creates no log groups and no evidence bucket of its own. Deleting the environment and the role is how the service is turned off again: there is no separate account opt-in.

## Things to know

* The first discovery after you create an environment can take up to an hour (AWS docs), so run `./run.sh --prepare` ahead of time. Project tag filters read tags from Assurance's Config recorder, so a resource shows up only after the recorder has its tags.
* The security group's gap rule is SSH only, from `10.0.0.0/8`, not `0.0.0.0/0`: this repo does not create internet-open or all-ports rules, and the group is attached to nothing. The `NET-1` requirement checks for an SSH rule from any source, so it still applies.
* The SNS topic denies publishes that do not use TLS (`enforce_ssl`). That is encryption in transit; `ENC-1` checks encryption at rest with a KMS key, so that gap is unchanged.
* `cdk list` lists the stacks the app defines, deployed or not, so it is never empty. The teardown proves the stack is gone with `describe-stacks` instead.

UNVERIFIED (not seen live, because nothing ran in AWS):

* Which findings the three controls produce, their priorities, and whether the task text names the bucket or group ID. `report` ties a finding to a sample resource only when its text or rationale names it, and says so.
* How long one assessment of three controls takes, and how long after the fix deploy the change is picked up (`settle_minutes`, default 5).
* When the first daily assessment starts after enabling a `SCHEDULED` framework (AWS docs say it begins without further action; the timing was not seen). The script joins a running one if it finds it.
* Whether `ListAssessments` filtered by `assessment-id` returns one row or one row per control for a framework-level assessment; the poller handles both.
* That `ResourceNotFoundException` is what `DisableFramework` and `DeleteProject` return once the item is gone.
* That governed resources are counted per project (3 here, 4 if Assurance discovers the VPC flow log) rather than per environment. Either way it stays under one batch of 100.
* CloudFormation or CDK resource types for Assurance: none were found, so the script uses the API.

## Optional: ask about the top finding from an AI assistant

AWS hosts an Assurance MCP server at `https://assurance.<region>.api.aws/mcp`. Add it to your MCP client with the `mcp-proxy-for-aws` proxy, which signs requests with your AWS credentials:

```json
{
  "mcpServers": {
    "assurance": {
      "command": "uvx",
      "args": ["mcp-proxy-for-aws@2.0.1", "https://assurance.us-west-2.api.aws/mcp",
               "--service", "assurance", "--region", "us-west-2"],
      "env": { "AWS_PROFILE": "YOUR_PROFILE", "AWS_REGION": "us-west-2" }
    }
  }
}
```

Then ask: "In environment r094-env, project r094-gaps, what is the highest priority open task and how do I fix it?" The server includes tools that change data (start assessments, delete frameworks), so use a read-only profile (`assurance:Get*`, `assurance:List*`, `assurance:BatchGet*`) if you only want answers. AWS also recommends installing the `assurance-compliance` skill. Source: [Using the AWS Assurance MCP server](https://docs.aws.amazon.com/assurance/latest/userguide/mcp-server.html), fetched 2026-12-08.

## Sources (fetched 2026-12-08)

* [Getting started with AWS Assurance](https://docs.aws.amazon.com/assurance/latest/userguide/getting-started.html): environment, service-linked role, projects, assessment flow, daily and continuous modes, cleanup.
* [Setting up AWS Assurance](https://docs.aws.amazon.com/assurance/latest/userguide/setting-up.html): Regions and endpoints, `iam:CreateServiceLinkedRole`, deleting the service-linked role, the Config recorder, discovery taking up to an hour.
* [Managing environments and projects](https://docs.aws.amazon.com/assurance/latest/userguide/managing-environments-projects.html): resource filter syntax, the CloudFormation stack tag, deleting an environment and what it deletes.
* [Custom frameworks and controls](https://docs.aws.amazon.com/assurance/latest/userguide/custom-frameworks.html) and [Control intents reference](https://docs.aws.amazon.com/assurance/latest/userguide/control-intents.html).
* [Remediation tasks](https://docs.aws.amazon.com/assurance/latest/userguide/remediation-tasks.html): one task per unmet requirement, closed by the next assessment.
* [AWS Assurance pricing](https://aws.amazon.com/assurance/pricing/) and [Actions defined by AWS Assurance](https://docs.aws.amazon.com/assurance/latest/userguide/security-iam-actions.html).
* botocore 1.44.20 service model `assurance` (API version 2022-07-26, protocol `smithy-rpc-v2-cbor`): every operation and parameter name used here.

## Files

* `run.sh`, `setup.sh`, `verify.sh`, `teardown.sh`, `lib.sh`: the commands.
* `cdk/`: the sample stack (`gaps_stack.py`) and app (`app.py`).
* `src/r094/`: `assurance.py` (every Assurance call), `findings.py` (ranking, diff, verdict), `framework.py` (the three controls), `config.py`, `cli.py`.
* `tests/`: stubbed-client tests, logic tests, CDK template tests.
* `demo-script.md`: the presenter guide.

## License

This sample is licensed under the MIT-0 License. See the [LICENSE](LICENSE) file.
