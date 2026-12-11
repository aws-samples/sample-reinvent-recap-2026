# R166 AWS Lambda Web Functions: demo script

**Length:** 6 minutes live (local + Emulator), 10 minutes with the real AWS part (15 minutes setup beforehand)   **Audience:** web and API developers, anyone running Express, Hono, Fastify or Next.js   **Format:** live demo, booth (local + Emulator only), workshop

## The point (say this first)

"Lambda Web Functions let you run an ordinary web server on Lambda. No handler, no adapter: your code listens on a port. And one execution environment serves many requests at once, so 200 people holding a live stream open doesn't mean 200 environments, and you pay for the CPU you use, not the time you spend waiting."

## Before you present

### What must be running or signed in

| Need | Check with | Expected |
|---|---|---|
| Node.js 22+ and curl | `node --version`, `curl --version` | v22 or later (Lambda runs Node.js 24); curl 7.68 or later (for `--parallel-immediate`) |
| AWS CLI v2 with the `lambda-web` commands | `aws lambda-web help` | A help page listing `deploy`. If not, update the AWS CLI |
| **Emulator part:** Docker Desktop running **and signed in** | `docker ps` | A (possibly empty) table. "Sign in to continue using Docker Desktop" means you must sign in in Docker Desktop with your work account |
| **Real AWS part:** signed in to AWS in this terminal | `aws sts get-caller-identity --profile <name>` | Your account ID. If it says the token expired, run `aws sso login --profile <name>` |
| Real AWS: a launch Region | | us-east-1, us-east-2, us-west-2, ap-northeast-1 or eu-west-1 |
| Ports free | | 3000 (local app); 9297 to 9317 (Emulator and its endpoint ports) |

### Setup (15 minutes before, not on stage)

1. Get the repo: `git clone https://github.com/aws-samples/sample-reinvent-recap-2026.git && cd sample-reinvent-recap-2026/R166-lambda-web-functions`
2. Offline check: `tests/run-tests.sh` ends with `All checks passed.`
3. Emulator dry run: `./run.sh --emulator`. The first run builds the Emulator image (about a minute). It ends with `Wrote .../out/emulator-support.md`.
4. **If you will show real AWS, deploy now** (deploying on stage takes up to a minute): `./deploy.sh --profile <name> --region <region>`. Note the URL it prints (also in `out/url.txt`). The dashboard URL with the demo token, which the CPU button needs, is in `out/dashboard-url.txt`.
5. **Warm it up with one load run:** `./load.sh "$(cat out/url.txt)"`. The first burst after a deploy spreads wide (in testing: 10 environments with 20 streams each) because Lambda adds environments before existing ones fill up. The second run packs them tightly (5 environments, up to 64 each), which is the picture you want on stage.
6. Optional: copy `config.example.yaml` to `config.yaml` and set `profile`, `region` and `load_seconds` (30 s is good on stage; 10 s for a quick run).

### Screen layout

* **Left:** browser with the dashboard (local `http://127.0.0.1:3000`, later the live URL).
* **Right:** terminal in the demo folder, font size 18 or larger.
* Have `app/index.js` open in an editor tab to show the one line that reads `AWS_LAMBDA_HTTP_ENDPOINT`.

## The demo

| Time | Step | Say | Run | You should see |
|---|---|---|---|---|
| 0:00 | The point | The opening above. | | |
| 0:30 | Show the code | "It's a plain Node HTTP server. The only Lambda thing is this: listen on the host and port in one environment variable." | Show `app/index.js` (the `AWS_LAMBDA_HTTP_ENDPOINT` line and `http.createServer`) | |
| 1:00 | Run it locally | "Same file, on my laptop." | `./run.sh --keep` | `Starting the app...`, then the load test begins |
| 1:15 | Watch the dashboard | "I'm opening 300 live streams, 200 at once." | Refresh `http://127.0.0.1:3000` in the browser | Open streams climbs to about 200 |
| 1:45 | Read the result | "One process held 200 open streams and used well under a second of CPU, because it was waiting, not working. That's the model Web Functions bill on." | | `Streams opened (200): 300` and one environment: `held 300 of these streams  peak 200 open at once  CPU ~100 ms (your machine)` |
| 2:15 | Stop local | | `./teardown.sh` | `Teardown complete.` |
| 2:30 | Same deploy, on the Emulator | "Before I touch an account: here's the exact deploy command running against AWS Emulator on my machine." | `./run.sh --emulator --keep` | `aws lambda-web deploy ... OK`, the read-back calls `OK`, then `GET http://127.0.0.1:9298/api/stats ... OK` |
| 3:30 | Open it | "The Emulator created the function, revision and endpoint, and serves the endpoint locally. My unchanged code answers." | Open the URL from `out/emulator-support.md` (usually `http://127.0.0.1:9298`) | The dashboard loads. It polls instead of streaming, because the Emulator runs each request to completion |
| 4:00 | Stop the Emulator | | `./teardown.sh` | `Teardown complete.` |
| 4:15 | Real AWS: the live URL | "And this is the same folder deployed with that one command, a few minutes ago." | Open the URL from `out/dashboard-url.txt` (it ends in `#token=...`; keep that tab off the shared screen's address bar) | `Served from Lambda Web Function in <region>` |
| 4:45 | Load the live URL | "Same 300 streams, against the real thing. Each stream tells us which environment is holding it." | `./load.sh "$(cat out/url.txt)"` | `Streams opened (200): 300`, then about 5 environments holding up to 64 streams each, about 1 s of CPU in total (real run, 7 Dec: 64, 64, 64, 58, 50) |
| 5:45 | Say the number | "300 open connections, 5 environments, one second of CPU. With one request per environment that would be up to 200 environments." | | |
| 6:00 | What CloudWatch says | "The runtime writes a summary per environment every minute." | `./query-logs.sh --minutes 5` (2 minutes after the load; rerun if it says no records yet) | Peak concurrent requests on one environment: 64; total CPU: a couple of seconds |
| 6:45 | CPU billing, visibly | "Here's actual work." | Press **Generate CPU load** on the dashboard | The CPU line jumps for about 1.5 s, then drops to near zero |
| 7:15 | Use cases | See talking points. | | |

Short on time: do 0:00 to 2:15 (local) and the live URL from `out/url.txt`, skipping the Emulator.

## Talking points

* **The so what:** you can take the web server you already have, Express, Hono, Fastify or Next.js, and run it on Lambda with one command. One environment serving many concurrent requests is what makes streaming, server-sent events and LLM token streaming practical, and active-CPU billing means waiting on a database or a model costs little.
* **Use cases, for example:** an API backend for a mobile app; a server-rendered storefront; a chat UI that streams model responses token by token; internal tools you'd rather not run on a server you manage.
* **Revisions and endpoints:** every deploy creates an immutable revision, and an endpoint can split traffic between revisions (canary) with one call.
* **Things to know:** launch Regions are N. Virginia, Ohio, Oregon, Tokyo and Ireland, on Node.js 24 for Arm64. Each environment handles up to 128 concurrent requests (64 by default). Requests over the endpoint's rate or environment limits get a 429 straight away. The default endpoint is public; use `IamAuth` or CloudFront with origin access control for private origins.
* **AWS Emulator:** the same `aws lambda-web deploy` works locally against AWS Emulator, so a developer or an AI coding agent can rehearse deploys with no account. The Emulator runs the code with a subset of Node's core modules and a fresh engine per request, so it's for checking the deploy and the responses, not for load or streaming.

## Reset between runs

```bash
./teardown.sh                 # stops the local app and the Emulator
```

Keep the real AWS deployment between sessions if you'll present again soon; redeploying is `./deploy.sh` (it ships a new revision to the same endpoint). Counters on the live dashboard reset when environments are recycled.

## Teardown (after the event)

```bash
./teardown.sh --real-aws --profile <name> --region <region>
./teardown.sh --check        # read-only: what still exists
./teardown.sh --all --yes    # every mode: local, Emulator, real AWS (function, role, log groups)
```

Deletes the Web Function (all revisions and endpoints) and the CLI-created role `awscli-lambdaweb-<name>`. It leaves the shared S3 deploy bucket and the log group. Cost of a demo run is a few cents; memory is billed while environments exist, and the endpoint is public, so tear down when you're done.

## If something goes wrong

| Symptom | Likely cause | Fix |
|---|---|---|
| `Something is already listening on port 3000` | A previous local run is still up | `./teardown.sh`, or set `local_port` in `config.yaml` |
| `Sign in to continue using Docker Desktop` | Docker Desktop not signed in | Sign in in Docker Desktop (work account), wait for "Engine running", retry |
| Emulator endpoint `not reachable` | The Emulator was started without the endpoint port range (for example by another demo) | `./teardown.sh` then `./run.sh --emulator` |
| Emulator returns `502 The web function did not produce a response` | The code used a module the Emulator does not provide (`fs`, `crypto`, `net`) | Keep to the core modules listed in the README; check `docker logs aws-emulator-9297` for the reason |
| Some `503` on the Emulator endpoint | The Emulator runs a limited number of requests at once | Expected; it's not a load-testing target |
| `Your AWS CLI has no 'lambda-web' commands` | Old AWS CLI | Update the AWS CLI v2 |
| `Token has expired and refresh failed` | SSO session expired | `aws sso login --profile <name>` |
| Deploy says the Region is not supported | Not a launch Region | Use one of the five listed above |
| `Throttled (429)` in the load test | Endpoint `rateLimit` or `maxEnvironments` reached | Expected behaviour; lower `load_parallel` or raise the limits on the endpoint |
| `query-logs.sh` says no summary records yet | Summaries are written about once a minute | Wait a minute and run it again |

## Questions you may get

* **How is this different from Lambda with a function URL?** An Event Function handles one request per environment and needs a handler; a Web Function is your HTTP server, many concurrent requests per environment, billed on active CPU.
* **Can I use CloudFormation instead of the CLI?** Yes, Web Functions can be defined with CloudFormation; this demo uses the one-command CLI deploy.
* **Does it work in a VPC?** Yes, Web Functions support VPC connectivity.
* **Python?** The CLI's `deploy --hello-world --runtime python` creates a Python starter; check the docs for the runtimes available in your Region.
