# R166 AWS Lambda Web Functions: a plain Node.js web server, unchanged, on Lambda

This is sample code, for non-production usage. You should work with your security and legal teams to meet your organizational security, regulatory and compliance requirements before deployment.

<p align="center"><a href="video/r166-lambda-web-functions.mp4"><img src="video/r166-lambda-web-functions-poster.jpg" alt="Play the R166 video: AWS Lambda Web Functions: a plain Node.js web server, unchanged, on Lambda (65 s, no sound)" width="480"></a></p>

**Video:** [r166-lambda-web-functions.mp4](video/r166-lambda-web-functions.mp4), 65 seconds, no sound. GitHub offers it as a download; open it in any video player. Scenes and sources: [video/README.md](video/README.md).

> **Quick start**
>
> * **Shows:** AWS Lambda Web Functions: a plain Node.js `http` server, unchanged, holds 300 streaming requests (200 open at once) in a few execution environments.
> * **Needs:** Node.js 22+ and curl for local mode; Docker running and signed in plus the AWS CLI for the Emulator; a signed-in AWS session for live AWS.
> * **Run:** `./run.sh` runs local mode (the default, no account). Emulator: `./run.sh --emulator`. Live AWS: `./run.sh --real-aws` (asks first; the endpoint is public; Region defaults to us-east-1; override with `--region`).
> * **PASS looks like:** `Streams that received events: 300` and `Execution environments that held them: 1` (local); `PASS Live at <URL>`, then a few environments in the CloudWatch summary (live AWS).
> * **Teardown:** `./teardown.sh` removes what this demo created (`./teardown.sh --real-aws` for the AWS deploy); `./teardown.sh --check` lists what is left and deletes nothing.
> * **More:** [Run it in 5 minutes](#run-it-in-5-minutes-local-no-account), [On AWS Emulator](#on-aws-emulator-no-account), [On real AWS](#on-real-aws), [Cost](#cost)

Lambda Web Functions run a standard port-listening HTTP server on Lambda, with no handler rewrite and no adapter. One execution environment serves many requests at once (up to 128, 64 by default), and you pay for the CPU your code actually uses rather than the time it spends waiting. You deploy with one command and get an HTTPS endpoint.

This demo uses one small app, `app/index.js`: a plain Node.js `http` server with no dependencies that streams a live dashboard over server-sent events. The same file runs three ways:

| Mode | Command | Needs | What you see |
|---|---|---|---|
| Local (default) | `./run.sh` | Node.js 22+, curl | The app on your machine; 300 streaming requests, 200 open at once, all held by one process |
| AWS Emulator | `./run.sh --emulator` | Docker (signed in), AWS CLI | The same app deployed with `aws lambda-web deploy` to the Emulator, which serves it on a local endpoint. No account |
| Real AWS | `./run.sh --real-aws` | AWS account, signed-in profile, AWS CLI | A live HTTPS URL, the same load test, and CloudWatch showing how few environments and CPU seconds it took |

The only Lambda detail in the code is one line: listen on the host and port in `AWS_LAMBDA_HTTP_ENDPOINT`, falling back to `127.0.0.1:3000` locally.

Read more: [Announcing AWS Lambda Web Functions](https://aws.amazon.com/blogs/aws/announcing-aws-lambda-web-functions-for-fast-consistent-web-app-performance-anywhere/), [Exploring Lambda Web Functions for building web applications](https://aws.amazon.com/blogs/compute/exploring-aws-lambda-web-functions-for-building-web-applications/), [Web Function permissions](https://docs.aws.amazon.com/lambda/latest/dg/web-functions-permissions.html).

## Run it in 5 minutes (local, no account)

```bash
git clone https://github.com/aws-samples/sample-reinvent-recap-2026.git
cd sample-reinvent-recap-2026/R166-lambda-web-functions
./run.sh --keep          # starts the app, runs the load test, leaves the app running
open http://127.0.0.1:3000
./teardown.sh            # stop it
```

Expected output from a real run (numbers vary):

```
Requests sent:        300 in 12s
Streams opened (200): 300
Streams that received events: 300

Execution environments that held them: 1
  environment 3e7044  held 300 of these streams  peak 200 open at once  CPU 115 ms  (your machine)
```

One process held 200 open streams at once for about a tenth of a second of CPU, because it spends its time waiting, not computing.

## On AWS Emulator (no account)

```bash
./run.sh --emulator            # deploy, call the endpoint, delete
./run.sh --emulator --keep     # leave it running; the URL is in out/emulator-url.txt
```

This starts an Emulator (Docker on macOS and Windows) with a small range of resource endpoint ports published on `127.0.0.1`, then runs the same `aws lambda-web deploy --name ... --code app` you would run against AWS. The Emulator creates the Web Function, its first revision and a `dev` endpoint, and serves the endpoint on `http://127.0.0.1:9298`. Requests there run `app/` and return its responses. The script then reads everything back, calls the endpoint, and deletes the function. Results are written to `out/emulator-support.md`.

Things to know about the Emulator for this release:

* It runs the revision's code in an embedded JavaScript engine, a fresh one per request, with the core modules `http`, `events`, `path`, `url`, `querystring`, `util`, `os` and `buffer`. There is no `fs`, `crypto` or `net`. That is why the app keeps its HTML in `app/page.js` and burns CPU with plain JavaScript.
* Because each request gets a fresh engine, in-memory counters reset per request and streaming responses are not held open. The dashboard notices and polls instead. Use local mode for the streaming view and real AWS for the "many requests per environment" story.
* It runs a limited number of requests at the same time. The probe sends 20 requests, 10 at a time, and records the status codes it got.
* The published fidelity tests for `lambda-web` pass 24 of 24 at the time of writing (Emulator release v1.0.1111).

## On real AWS

```bash
aws sso login --profile <your-profile>      # or however you sign in
./run.sh --real-aws --profile <your-profile> --region us-east-1
```

It prints the account and Region, warns that the endpoint is public, and asks before creating anything. Then it:

1. deploys `app/` with `aws lambda-web deploy`, caps the endpoint at 20 execution environments and 500 requests per second (`max_environments`, `rate_limit`), sets a random demo token for this deployment, and saves the URL to `out/url.txt` (the dashboard URL with the token is in `out/dashboard-url.txt`),
2. opens 300 streaming requests against it, 200 at once, 30 s each,
3. waits about a minute and runs a CloudWatch Logs Insights query over the runtime's per-environment summaries.

Output from a real run in us-east-1 on 7 December 2026 (your numbers will differ):

```
Requests sent:        300 in 60s
Streams opened (200): 300
Streams that received events: 300

Execution environments that held them: 5
  environment a6409b  held  64 of these streams  peak  64 open at once  CPU 200 ms  (Lambda Web Function in us-east-1)
  environment bd5345  held  64 of these streams  peak  64 open at once  CPU 201 ms  (Lambda Web Function in us-east-1)
  environment ecfeb1  held  64 of these streams  peak  64 open at once  CPU 203 ms  (Lambda Web Function in us-east-1)
  environment 56a18c  held  58 of these streams  peak  58 open at once  CPU 206 ms  (Lambda Web Function in us-east-1)
  environment a5b532  held  50 of these streams  peak  50 open at once  CPU 258 ms  (Lambda Web Function in us-east-1)

CPU used by those environments in total: 1.07 s
...
Execution environments that reported: 13  (every environment that existed in the window, busy or idle)
Requests completed:                 264  (a stream counts when it ends)
Peak concurrent requests on one environment: 64
Total CPU across all environments: 2.45 s
```

Five environments held 300 open streams, each up to its limit of 64 (the default `maxConcurrencyPerEnvironment`), for about a second of CPU between them. An Event Function serves one request per environment, so 200 open streams would need up to 200 environments.

The very first load after a fresh deploy can spread wider: in the first run of the same test, a cold burst of 200 streams landed on 10 environments with 20 each, because Lambda adds environments before existing ones fill up. Run the load twice and the second run shows the packing above.

`load.sh` reads the spread from the streams themselves: every event names the environment that sent it. A separate request to `/api/stats` would not tell you much, because Lambda routes each request independently and it usually lands on another environment.

Open the dashboard URL that `deploy.sh` printed (it ends in `#token=...`) in a browser to watch one environment's counters and press **Generate CPU load** to see the CPU chart rise and fall. The button needs the token; without it the endpoint answers 403.

Clean up when done:

```bash
./teardown.sh --real-aws --profile <your-profile> --region us-east-1
```

That deletes the Web Function (with all its revisions and endpoints) and the IAM role the CLI created (`awscli-lambdaweb-<name>`). It keeps the shared versioned S3 deploy bucket (`awscli-lambdaweb-<account>-<region>-an`), which every CLI-deployed Web Function in that Region uses, and the log group `/aws/lambda/web/<name>`.

`./teardown.sh --check` lists what exists (local server, Emulator, Web Function, role, log groups) and deletes nothing. `./teardown.sh --all --yes` tears down every mode, including real AWS and the log groups; the shared bucket stays.

What stays after cleanup keeps a little data. The log group has no retention setting, so if you keep it, set one: `aws logs put-retention-policy --log-group-name /aws/lambda/web/<name> --retention-in-days 7`. The shared bucket is versioned and keeps one code zip per deploy. If you no longer deploy Web Functions in that Region, empty it (all object versions) and remove it as described in [Emptying a bucket](https://docs.aws.amazon.com/AmazonS3/latest/userguide/empty-bucket.html), or add a lifecycle rule that expires noncurrent versions.

### Cost

* Local and Emulator: $0.
* Real AWS, one run of about 30 minutes: a few cents at most. Requests, active CPU time and memory are billed separately, and memory is billed for as long as an execution environment exists. See [AWS Lambda pricing](https://aws.amazon.com/lambda/pricing/).
* Left running: environments scale down when idle, but tear the demo down when you finish, and the endpoint is public.

### Permissions

`operator-policy.json` is a least-privilege policy for the identity that runs `deploy.sh`, `query-logs.sh` and `teardown.sh`. Replace `REGION` and `ACCOUNT_ID`, and check it with `aws accessanalyzer validate-policy --policy-type IDENTITY_POLICY` before you use it. In short:

* Web Function actions (`lambda:CreateWebFunction`, `lambda:CreateWebFunctionRevision`, `lambda:CreateWebFunctionEndpoint`, `lambda:UpdateWebFunctionEndpoint`, `lambda:Get*`, `lambda:List*`, `lambda:DeleteWebFunction`, `lambda:DeleteWebFunctionEndpoint`, `lambda:DeleteWebFunctionRevision`, `lambda:TagResource`) only on Web Functions whose name starts with `r166-`.
* The execution role is only `awscli-lambdaweb-r166-*`. `iam:PassRole` on it carries the condition `iam:PassedToService = lambda.amazonaws.com`, and `iam:AttachRolePolicy` carries the condition `iam:PolicyARN = arn:aws:iam::aws:policy/service-role/AWSLambdaBasicExecutionRole`. Without those two conditions the identity could attach an administrator policy to the role and run code as that role.
* `s3:CreateBucket`, `s3:ListBucket`, `s3:PutBucketVersioning`, `s3:PutObject`, `s3:GetObject`, `s3:GetObjectVersion` on the shared deploy bucket `awscli-lambdaweb-<account>-<region>-an`.
* `logs:StartQuery` and `logs:DeleteLogGroup` on `/aws/lambda/web/r166-*`; `logs:GetQueryResults` and `logs:DescribeLogGroups` have no resource-level scope.
* `sts:GetCallerIdentity` needs no statement.

The policy assumes the CLI attaches `AWSLambdaBasicExecutionRole` to the role it creates and does not write an inline role policy. If your first deploy is refused on `iam:AttachRolePolicy` or `iam:PutRolePolicy`, read the denied action in the error and widen only that statement. If you change `function_name`, keep the `r166-` prefix or edit the policy.

Known limits of this policy, accepted for a demo:

* The S3 statement covers the whole shared deploy bucket, so this identity can read and write the code objects of any other Web Function the CLI deployed in that Region. The CLI owns that bucket name, so it cannot be scoped per function.
* `iam:CreateRole` has no permissions-boundary condition and nothing limits the role's trust policy. The role only gets the basic logging policy, so the impact is small. In a shared account, add a permissions boundary or an SCP.
* The policy was written from the calls the CLI is documented to make. The endpoint and revision delete actions are separate actions in the Service Authorization Reference and are included in case `delete-web-function` checks them. It has not been run end to end with this exact policy; if a call is refused, the error names the missing action.

The function's own execution role only needs to write logs (the CLI attaches that). The deploying identity uses its own permissions to create the function, not the execution role's. To use an existing role, pass `--execution-role-arn` to `aws lambda-web deploy`.

### Things to know

* Web Functions are available in US East (N. Virginia), US East (Ohio), US West (Oregon), Asia Pacific (Tokyo) and Europe (Ireland), and run Node.js 24 on Arm64 with 2 vCPUs and 2 GB of memory per environment.
* The default endpoint auth type is `ApplicationManaged`, which means public: your code handles sign-in. This app has no user sign-in. What each route does without one:

  | Route | Without credentials |
  |---|---|
  | `GET /`, `GET /api/stats`, `GET /api/events`, `GET /healthz` | Open. They show only counters, a random environment id, the runtime version and the Region. A stream holds one connection for up to `timeout_seconds` |
  | `POST /api/cpu` (burns about 1.5 s of CPU) | Closed: HTTP 403 unless the request has the header `x-r166-token` with the token `deploy.sh` generated for this deployment. The dashboard reads it from the `#token=` part of the URL, which a browser never sends to the server. Local mode on your own machine needs no token, only the fixed header `x-r166-token: local` (the dashboard sends it), so a web page on another site cannot trigger it |
  | Anything else, or a malformed request | 404 or 400. A bad request cannot stop the server |

  Set `auth_type: IamAuth` in `config.yaml` to require SigV4-signed requests for every route instead; a browser then cannot open it directly.
* `deploy.sh` sets `--max-environments` (default 20) and `--rate-limit` (default 500 requests per second) on the endpoint, so a flood of requests cannot grow the number of environments you pay for without limit. If you see 429 in `load.sh` output on a first run, raise `rate_limit` in `config.yaml`. The API accepts a rate limit of 0 to block all traffic at once while you investigate; tearing the demo down is the cleaner stop.
* Requests above an endpoint's `rateLimit` or `maxEnvironments` get HTTP 429 and are not queued. `load.sh` counts them.
* Each environment reports only its own connections, because Lambda routes each request independently with no session affinity. Refresh the dashboard to land on another environment.
* For a global endpoint, deploy again with `--endpoint-name global --endpoint-type MultiRegion --regions us-east-1,eu-west-1`. An endpoint's type and Regions are fixed when it is created.

## Configure it

Copy `config.example.yaml` to `config.yaml`. Keys: `local_port`, `load_total`, `load_parallel`, `load_seconds`, `emulator_port`, `profile`, `region`, `function_name`, `endpoint_name`, `auth_type`, `timeout_seconds`, `max_environments`, `rate_limit`. `deploy.sh` rejects a name, auth type, Region or number that is out of shape before it calls AWS. Flags (`--profile`, `--region`, `--config`) win over the file; the file wins over defaults.

## Files

| File | What it does |
|---|---|
| `app/index.js`, `app/page.js` | The app: a plain Node.js HTTP server and its dashboard page. Deployed as is |
| `run.sh` | The demo in each mode |
| `load.sh URL` | Opens many streaming requests and reports what the server saw |
| `deploy.sh` | Real AWS deploy (wraps `aws lambda-web deploy`); bounds the endpoint and sets the demo token |
| `operator-policy.json` | Least-privilege IAM policy for the person who runs the scripts |
| `query-logs.sh` | CloudWatch Logs Insights summary: environments, requests, peak concurrency, CPU |
| `emulator-probe.sh` | Emulator mode: deploy, read back, call the endpoint, delete; writes `out/emulator-support.md` |
| `teardown.sh` | Stops local and Emulator runs; `--real-aws` deletes the Web Function and role; `--check` reports; `--all` removes everything |
| `demo-script.md` | Presenter guide |
| `tests/` | `run-tests.sh` (offline checks) and the app's unit tests |

Deployment uses the CLI's one-command deploy rather than CDK or CloudFormation. It creates the function, revision, endpoint, role and bucket in one step, and running it again ships a new revision.

## Tests

```bash
tests/run-tests.sh
```

Offline: script syntax, the app's unit tests (dashboard, 50 concurrent streams in one process, CPU burn, the token check on `POST /api/cpu`, malformed requests), `deploy.sh` run against a stand-in `aws` command (no AWS call) to check the limits, token and input checks, that your AWS CLI has the `lambda-web` commands this demo uses, and a short local load test. The Emulator and real AWS paths are exercised by `./run.sh --emulator` and `./run.sh --real-aws`.

## License

This sample is licensed under the MIT-0 License. See the [LICENSE](LICENSE) file.
