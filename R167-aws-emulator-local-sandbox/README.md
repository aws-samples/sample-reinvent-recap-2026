# R167 AWS Emulator: a local AWS you can reset, isolate and run in CI

This is sample code, for non-production usage. You should work with your security and legal teams to meet your organizational security, regulatory and compliance requirements before deployment.

<p align="center"><a href="video/r167-aws-emulator-local-sandbox.mp4"><img src="video/r167-aws-emulator-local-sandbox-poster.jpg" alt="Play the R167 video: AWS Emulator: a local AWS you can reset, isolate and run in CI (65 s, no sound)" width="480"></a></p>

**Video:** [r167-aws-emulator-local-sandbox.mp4](video/r167-aws-emulator-local-sandbox.mp4), 65 seconds, no sound. GitHub offers it as a download; open it in any video player. Scenes and sources: [video/README.md](video/README.md).

> **Quick start**
>
> * **Shows:** AWS Emulator: the same SDK code runs against a local AWS (S3, DynamoDB, SQS, STS) in milliseconds, two Emulators keep separate state, an unimplemented call returns `501 NotImplemented`, and stopping it removes everything.
> * **Needs:** Docker running and signed in (or the Emulator's Linux package), Node.js 22+ and the AWS CLI v2. No account for the default mode.
> * **Run:** `./run.sh` runs Emulator mode (the default; `--quick` runs the smoke test only). Live AWS: `./run.sh --real-aws` (asks first; Region defaults to us-east-1; override with `--region`).
> * **PASS looks like:** `8/8 checks passed in 3.2 s (emulator mode)` and `PASS Emulator stopped, port closed, its credentials and certificate deleted. Everything it held is gone.`
> * **Teardown:** `./teardown.sh` removes what this demo created (`./teardown.sh --real-aws` also sweeps AWS leftovers); `./teardown.sh --check` lists what is left and deletes nothing.
> * **More:** [Run it in 5 minutes](#run-it-in-5-minutes), [Run the same code against real AWS](#run-the-same-code-against-real-aws-optional), [Clean up](#clean-up), [Things to know](#things-to-know)

AWS Emulator is a local program that serves AWS APIs, so you can build and test against S3, DynamoDB, SQS, STS and many other services without an AWS account. This demo shows five things in about five minutes:

1. The same SDK code runs against the Emulator and, unchanged, against real AWS.
2. Calls come back in milliseconds, with no deployment and no account.
3. Two Emulators on different ports keep completely separate state.
4. An operation the Emulator does not implement yet fails immediately with `HTTP 501 NotImplemented`.
5. Stopping the Emulator removes everything it held.

AWS Emulator is for building and testing. It is not meant for production workloads or for testing security. It was released on 11 November 2026 and has no additional service fee; see the [announcement](https://aws.amazon.com/blogs/aws/test-your-applications-against-aws-locally-with-aws-emulator/) and the [user guide](https://docs.aws.amazon.com/emulator/latest/userguide/what-is-service.html).

## Run it in 5 minutes

You need Docker (macOS, Windows, or Linux) or the Emulator's Linux package, plus Node.js 22+, and the AWS CLI v2.

```bash
git clone https://github.com/aws-samples/sample-reinvent-recap-2026.git
cd sample-reinvent-recap-2026/R167-aws-emulator-local-sandbox
./run.sh
```

The first run builds the Emulator image (about a minute). `./run.sh` then:

1. starts an Emulator on port 9297 and waits for its health route,
2. points your shell at it and removes the common AWS credential variables from it, so the SDK signs with the Emulator's keys (the app also refuses to run in Emulator mode if a real key, session token, profile or container credential is still set),
3. runs a TypeScript (AWS SDK for JavaScript v3) smoke test against STS, S3, DynamoDB and SQS,
4. starts a second Emulator on port 9298 and shows that it cannot see the first one's bucket,
5. looks for an operation that returns `501 NotImplemented` and shows it,
6. stops everything and confirms the state is gone.

Expected output, from a real run on an Apple silicon Mac (timings vary):

```
Mode: emulator   Region: us-east-1   Run: 2612072012ozcf
PASS  sts: who am I                         60 ms  account 000000000000
PASS  s3: create bucket                     51 ms  r167-demo-bucket-2612072012ozcf
PASS  s3: put and get object                11 ms  read back "hello from run 2612072012ozcf"
PASS  s3: list objects                       3 ms  1 object
PASS  dynamodb: create table                3.0 s  r167-demo-table-2612072012ozcf ACTIVE
PASS  dynamodb: put and get item             8 ms  read back note="stored"
PASS  sqs: create queue                     48 ms  r167-demo-queue-2612072012ozcf
PASS  sqs: send, receive, delete            10 ms  received "ping"

8/8 checks passed in 3.2 s (emulator mode)
...
PASS Emulator B does not see r167-demo-isolation-43572: each Emulator keeps its own state, even though both report account 000000000000.
...
==> Not implemented yet: sagemaker ListNotebookInstances
  aws: [ERROR]: An error occurred (NotImplemented) when calling the ListNotebookInstances operation (reached max retries: 0): operation ListNotebookInstances is scaffolded but not implemented in this emulator
...
PASS Emulator stopped, port closed, its credentials and certificate deleted. Everything it held is gone.
```

The DynamoDB table takes a few seconds because the Emulator reports it as CREATING first, as AWS does. The first run also prints the image build log. The build imports the AWS publishing key and checks the package signature before it installs the package; if that check fails, the build stops.

Useful options: `./run.sh --quick` (smoke test only), `--keep` (leave the Emulator running), `--config my.yaml`.

## Configure it

Everything has a default. To change something, copy `config.example.yaml` to `config.yaml`:

| Key | Default | Meaning |
|---|---|---|
| `port`, `second_port` | 9297, 9298 | Ports for the two Emulators |
| `profile` | empty | AWS profile for `--real-aws` (empty means `AWS_PROFILE` or your default credentials) |
| `region` | us-east-1 | Region for `--real-aws` (the Emulator always uses us-east-1) |
| `name_prefix` | r167-demo | Prefix of every resource the demo creates. 3 to 31 lowercase letters, digits or hyphens; anything else is refused. `teardown.sh` deletes only names of the exact shape `<prefix>-(bucket\|table\|queue)-<run id>` and keeps any other name that starts with the prefix |
| `expected_account` | empty | Optional 12-digit account ID. When set, `run.sh --real-aws` and `teardown.sh` refuse to work in any other account |

Order of precedence: command-line flags, then `config.yaml`, then defaults.

There is no CDK app in this demo because nothing needs deploying: the Emulator is the environment. Demos that do deploy to AWS use a script, CLI commands, CloudFormation, CDK or Terraform, whichever works best for that release, always with a single setup command and a teardown.

## Run the same code against real AWS (optional)

```bash
./run.sh --real-aws --profile my-profile --region eu-west-1
```

It prints the account and Region, asks before creating anything, then creates and deletes one S3 bucket, one DynamoDB table and one SQS queue named `r167-demo-*`. If you stop it with Ctrl+C, it deletes what it created before it exits.

* **Cost:** well under US$0.01 for one run (a few requests, on-demand DynamoDB, resources deleted within seconds). Nothing is left running.
* **Permissions the caller needs** (least privilege; scope resources to names starting with `r167-demo-` if you want):
  * `sts:GetCallerIdentity`
  * `s3:CreateBucket`, `s3:PutObject`, `s3:GetObject`, `s3:ListBucket`, `s3:DeleteObject`, `s3:DeleteBucket`
  * `dynamodb:CreateTable`, `dynamodb:DescribeTable`, `dynamodb:PutItem`, `dynamodb:GetItem`, `dynamodb:DeleteTable`
  * `sqs:CreateQueue`, `sqs:SendMessage`, `sqs:ReceiveMessage`, `sqs:DeleteMessage`, `sqs:DeleteQueue`
  * `teardown.sh --real-aws` also needs `s3:ListAllMyBuckets`, `dynamodb:ListTables`, `sqs:ListQueues`
* **Emulator mode needs no permissions and no account.**

A policy you can paste, scoped to the default `r167-demo-` prefix. Replace `123456789012` with your account ID (and `r167-demo` if you changed `name_prefix`). `sts:GetCallerIdentity` needs no permission, and the three list actions do not support resource-level scoping, so they use `*`.

```json
{
  "Version": "2012-10-17",
  "Statement": [
    {
      "Sid": "R167Buckets",
      "Effect": "Allow",
      "Action": ["s3:CreateBucket", "s3:ListBucket", "s3:DeleteBucket"],
      "Resource": "arn:aws:s3:::r167-demo-*"
    },
    {
      "Sid": "R167Objects",
      "Effect": "Allow",
      "Action": ["s3:PutObject", "s3:GetObject", "s3:DeleteObject"],
      "Resource": "arn:aws:s3:::r167-demo-*/*"
    },
    {
      "Sid": "R167Table",
      "Effect": "Allow",
      "Action": ["dynamodb:CreateTable", "dynamodb:DescribeTable", "dynamodb:PutItem", "dynamodb:GetItem", "dynamodb:DeleteTable"],
      "Resource": "arn:aws:dynamodb:*:123456789012:table/r167-demo-*"
    },
    {
      "Sid": "R167Queue",
      "Effect": "Allow",
      "Action": ["sqs:CreateQueue", "sqs:SendMessage", "sqs:ReceiveMessage", "sqs:DeleteMessage", "sqs:DeleteQueue"],
      "Resource": "arn:aws:sqs:*:123456789012:r167-demo-*"
    },
    {
      "Sid": "R167TeardownList",
      "Effect": "Allow",
      "Action": ["s3:ListAllMyBuckets", "dynamodb:ListTables", "sqs:ListQueues"],
      "Resource": "*"
    }
  ]
}
```

## Files

| File | What it does |
|---|---|
| `run.sh` | The whole demo (Emulator mode, or `--real-aws`) |
| `isolate.sh` | Second Emulator, separate state |
| `unsupported.sh` | Finds an operation that returns 501 right now |
| `fidelity.sh` | Reads the published per-service fidelity scores and writes `fidelity.md` |
| `lib.sh` | Checks `port`, `second_port`, `name_prefix` and `expected_account` from the config before any script uses them, and picks out the resource names teardown may delete |
| `teardown.sh` | Stops Emulators; `--real-aws` removes leftovers; `--remove-image` deletes the image; `--check` reports what exists; `--all` does all of it |
| `app/` | The smoke test (TypeScript, AWS SDK v3) and its unit tests |
| `demo-script.md` | Presenter guide: prerequisites, setup, timed steps, reset, troubleshooting |
| `tests/run-tests.sh` | Offline checks (no Docker or account needed) |
| `../_shared/emulator/` | Start, stop, wait and environment scripts reused by other demos |

## Things to know

* **State is in memory.** Stopping the Emulator (Ctrl+C, `docker stop`, or `stop-emulator.sh`) deletes everything. There is no reset route: restart for a clean slate.
* **One account and one Region per Emulator.** The account is always `000000000000`; use another Emulator for another Region.
* **Fidelity varies by service and by release.** Run `./fidelity.sh`. At the time of writing the published scores for the services used here were roughly 88% to 95% of fidelity tests passed (S3, DynamoDB, SQS, STS); control plane APIs match AWS most closely, and data plane and infrastructure-as-code support vary by service.
* **Resource limit.** The container is limited to 2 GiB of memory with no swap. If it goes over, it stops (exit 137) and you lose its resources. Not for load tests.
* **SDK trust of the certificate.** The Emulator uses a self-signed certificate that is regenerated on each start. This demo sets `NODE_EXTRA_CA_CERTS` and `AWS_CA_BUNDLE` for you. Java needs `truststore.p12`; see the user guide's page [Pointing your AWS SDK at AWS Emulator](https://docs.aws.amazon.com/emulator/latest/userguide/point-sdk-to-emulator.html).
* **Telemetry.** The Emulator collects usage telemetry unless you turn it off. These scripts start it with `--telemetry off`. To turn it on, set `EMULATOR_TELEMETRY=on` before running. Details: [Telemetry in AWS Emulator](https://docs.aws.amazon.com/emulator/latest/userguide/telemetry.html).
* **Ports.** Docker publishes the Emulator port on `127.0.0.1` only, so other computers on your network cannot reach it.

## Use it with a coding agent

The Emulator has a skill for AI coding agents that can install it, start it and check whether your project's AWS calls are expected to work. You need the AWS CLI 2.35.0 or later:

```bash
aws agent-toolkit add-skill --skill-name aws-emulator --region us-east-1
```

Then ask your agent to set up the AWS Emulator for your project. See [Getting started with an AI coding agent](https://docs.aws.amazon.com/emulator/latest/userguide/getting-started-agent.html).

## Running it at an event

Open two terminals side by side. Run `docker logs -f aws-emulator-9297` on the left (start with `./run.sh --keep`) and the demo steps on the right, so the audience sees each request arrive. Run `./run.sh --quick` and `tests/run-tests.sh` once before going on stage.

## Tests

```bash
tests/run-tests.sh      # script syntax, config reader, environment file, Docker commands (dry run), TypeScript helper tests
```

These do not start a real Emulator. The end-to-end flow is `./run.sh`.

## Clean up

```bash
./teardown.sh --remove-image
./teardown.sh --check           # read-only: list Emulators, image and real AWS leftovers
./teardown.sh --all             # stop both Emulators, remove the image, sweep real AWS leftovers (prints account and Region, lists them and asks first; --yes skips only the question)
```

## License

This sample is licensed under the MIT-0 License. See the [LICENSE](LICENSE) file.
