# R167 AWS Emulator: demo script

**Length:** 5 minutes live (10 minutes setup beforehand)   **Audience:** developers, platform and CI teams, anyone using coding agents   **Format:** booth, live demo or workshop warm-up

## The point (say this first)

"AWS Emulator is a local AWS API. Your code, the AWS CLI and your coding agent talk to it exactly as they talk to AWS, but there's no account, no deployment and no bill, and calls come back in milliseconds. Today I'll show the same code running on it and on real AWS, two Emulators with separate state, and what happens when something isn't implemented yet."

## Before you present

### What must be running or signed in

| Need | Check with | Expected |
|---|---|---|
| Docker Desktop running (macOS/Windows) or Docker daemon (Linux). The Emulator runs in a container on macOS and Windows. | `docker info` | A "Server" section prints with no error. If it says it cannot connect, open Docker Desktop and wait for the whale icon to stop animating. |
| Docker CLI on your PATH | `docker --version` | A version prints. If not found, add Docker's `bin` folder to PATH (macOS: `/Applications/Docker.app/Contents/Resources/bin`). |
| Node.js 22+ | `node --version` | v22 or later |
| AWS CLI v2 | `aws --version` | `aws-cli/2.x`. (The coding agent skill needs 2.35.0 or later.) |
| Internet on the first run only | | The image build downloads the Emulator package. After that the demo works offline. |
| An AWS sign-in | Only for the optional "real AWS" ending. `aws sts get-caller-identity --profile <name>` | Your account ID |

Emulator mode needs **no AWS credentials**. Signing in to AWS is not required for the main demo, and the scripts unset any real credentials in their shell on purpose.

### Setup (10 minutes before, not on stage)

1. Get the repo and go to the demo folder:
   ```bash
   git clone https://github.com/aws-samples/sample-reinvent-recap-2026.git
   cd sample-reinvent-recap-2026/R167-aws-emulator-local-sandbox
   ```
2. Check everything offline: `tests/run-tests.sh`. It should end with `All checks passed.`
3. Do a full dry run: `./run.sh`. The first run builds the Emulator image (about a minute). It should end with `PASS Emulator stopped, port closed, its credentials and certificate deleted.` Docker Desktop must be **signed in** (organization accounts often enforce this), not just running.
4. Check the published fidelity scores so you can quote them: `./fidelity.sh` (writes `fidelity.md`). At the time of writing S3, DynamoDB, SQS and STS were roughly 88% to 95% of fidelity tests passed.
5. Optional config: copy `config.example.yaml` to `config.yaml` to change ports.
6. Pull up the user guide page "What is AWS Emulator?" in a browser tab in case of questions.

### Screen layout

Two terminals side by side, font size 18 or larger:

* **Left:** Emulator log. Start the Emulator once with `./run.sh --keep`, then run `docker logs -f aws-emulator-9297` here. Each request the demo sends shows up as a line.
* **Right:** the commands below.

## The demo

| Time | Step | Say | Run | You should see |
|---|---|---|---|---|
| 0:00 | The point | The opening above. | | |
| 0:30 | Show the Emulator is a local program | "This is a container listening on localhost only. It writes its own credentials and certificate." | `docker ps --filter name=aws-emulator` then `ls ~/.aws/emulator/9297` | One running container; files `emulator_credentials`, `config`, `ca.pem` |
| 1:00 | Point the shell at it | "I source one script. It sets the endpoint and also removes any real credentials, so nothing can reach my real account." | `source ../_shared/emulator/emulator-env.sh 9297 && aws sts get-caller-identity` | Account `000000000000`, ARN `...:user/emulator` |
| 1:30 | Run unchanged SDK code | "This is a normal TypeScript app using the AWS SDK. It has no Emulator-specific code." | `cd app && node dist/smoke.js --mode emulator; cd ..` | `PASS` lines for STS, S3, DynamoDB and SQS, each in milliseconds, then `8/8 checks passed`. Left terminal logs each request. |
| 2:30 | State is isolated | "A second Emulator on another port has its own state. Same account number, different world." | `./isolate.sh` | "Emulator B does not see ... bucket" |
| 3:15 | Optional: same errors as AWS | "It rejects bad calls the same way AWS does." | `aws dynamodb create-table --table-name ab --attribute-definitions AttributeName=id,AttributeType=S --key-schema AttributeName=id,KeyType=HASH --billing-mode PAY_PER_REQUEST` (shell must be pointed at the Emulator) | `ValidationException` saying the table name must be at least 3 characters |
| 3:30 | Not implemented yet | "If I call something the Emulator doesn't implement, it fails right away with a 501, not with silently wrong behaviour. That tells you to use real AWS or skip that step." | `./unsupported.sh` | "Not implemented yet: <operation>" and "HTTP 501 NotImplemented". If it says none of the candidates returned 501, say the Emulator now covers them. |
| 4:15 | Use cases | See talking points. | | |
| 4:30 | Reset | "Everything is in memory. Stopping it wipes it." | `./teardown.sh` | "Teardown complete." Then `docker ps` shows nothing. |
| 4:45 | Optional: same code on real AWS | "Same code, real account, asks first, deletes after." | `./run.sh --real-aws --profile <name>` | The account ID, a confirmation prompt, then the same PASS lines (slower, in hundreds of milliseconds) |

Run the whole thing in one command instead: `./run.sh` (add `--quick` to skip the isolation and 501 steps).

## Talking points

* **The so what:** you can build and test against AWS APIs on your laptop or in CI with no account, no deployment wait and no cost, and an AI coding agent can do the same safely.
* **Use cases:** running your test suite in CI against emulated S3, DynamoDB and SQS; letting a coding agent create and delete resources freely without touching an account; trying an SDK call before you deploy; teaching AWS in a room where nobody has an account.
* **Things to know:** the Emulator is for building and testing, not for production workloads or security testing. State lives in memory. One account and one Region per Emulator. Fidelity differs by service and release, and the scores are published with each release. Control plane APIs match AWS most closely. The container is limited to 2 GiB of memory. Telemetry is on by default in the Emulator; these scripts start it with telemetry off.
* **Coding agents:** `aws agent-toolkit add-skill --skill-name aws-emulator --region us-east-1` installs a skill that lets an agent install, start and check the Emulator for your project.

## Reset between runs

```bash
./teardown.sh          # stops both Emulators; in-memory state disappears with them
docker ps              # should show no aws-emulator containers
```

If a previous run crashed and left files behind: `ls ~/.aws/emulator`. The next start on the same port replaces them. Do not delete `~/.aws/emulator` while an Emulator is running.

## Teardown (after the event)

```bash
./teardown.sh --remove-image      # also removes the Docker image
./teardown.sh --check             # read-only: what still exists
./teardown.sh --all --yes         # everything: Emulators, image, real AWS leftovers
./teardown.sh --real-aws --profile <name>   # only if you ran the real AWS ending and want to sweep leftovers
```

Cost: Emulator mode is free. A real AWS run costs well under US$0.01 and deletes its resources.

## If something goes wrong

| Symptom | Likely cause | Fix |
|---|---|---|
| `Docker is installed but not running` | Docker Desktop is not started | Start Docker Desktop, wait until it says running, retry |
| `Sign in to continue using Docker Desktop. Membership in the [...] organization is required` | Your organization enforces Docker Desktop sign-in | Open Docker Desktop, click Sign in (top right) and sign in with your work account, then retry. Being logged in to the Mac is not enough |
| `'docker' is required but was not found` | Docker CLI not on PATH | Add Docker's bin folder to PATH, or open a new terminal |
| `Address already in use` / port busy | Another Emulator or app on 9297 | `./teardown.sh`, or change `port` in `config.yaml` |
| `AWS_ENDPOINT_URL is not set` | Ran the app without sourcing the env script | Use `./run.sh`, or `source ../_shared/emulator/emulator-env.sh 9297` first |
| TLS / `unable to verify the first certificate` | The Emulator's certificate is new on each start | Re-source the env script after every restart (it sets `NODE_EXTRA_CA_CERTS` and `AWS_CA_BUNDLE`) |
| `InvalidClientTokenId` or `AccessDenied: Sign the request with the emulator credentials` | Real credentials are still set in the shell | The env script unsets them; open a fresh terminal and source it again |
| Image build fails to download the package | No network on the first run | Connect and retry. After the first build no network is needed |
| `NotImplemented` in your own test | The Emulator does not implement that operation yet | Check `./fidelity.sh` output; use real AWS for that step |
| Emulator exits with code 137 | Went over the 2 GiB memory limit | Restart it; do not use it for load tests |

## Questions you may get

* **What does it cost, and under what licence?** There is no additional service fee. For the licence terms, see the [user guide](https://docs.aws.amazon.com/emulator/latest/userguide/what-is-service.html).
* **Does it support CDK or CloudFormation?** Support varies by service. Check the fidelity scores, and probe your own template.
* **Can I run it without Docker?** On Linux you can install the RPM or Debian package. On macOS and Windows it runs in Docker.
* **Can it run in CI?** Yes. Start it, wait for `/__admin/health`, point the SDK at it, run your tests, stop it. `--idle-timeout` stops a forgotten one.
* **Does it check IAM permissions?** No. It signs and verifies requests but does not evaluate IAM policies, so do not use it to test security.
