# R101 AWS Credential Daemon (credsd): AWS credentials sealed by your machine's hardware keystore

This is sample code, for non-production usage. You should work with your security and legal teams to meet your organizational security, regulatory and compliance requirements before deployment.

<p align="center"><a href="video/r101-credsd-hardware-backed-credentials.mp4"><img src="video/r101-credsd-hardware-backed-credentials-poster.jpg" alt="Play the R101 video: AWS Credential Daemon (credsd): AWS credentials sealed by your machine's hardware keystore (65 s, no sound)" width="480"></a></p>

**Video:** [r101-credsd-hardware-backed-credentials.mp4](video/r101-credsd-hardware-backed-credentials.mp4), 65 seconds, no sound. GitHub offers it as a download; open it in any video player. Scenes and sources: [video/README.md](video/README.md).

> **Quick start**
>
> * **Shows:** AWS Credential Daemon (credsd, preview) seals your IAM Identity Center sign-in in the hardware keystore, hands the AWS CLI short-lived sessions, narrows one with `--policy`, and logs the process tree of every request.
> * **Needs:** credsd installed and running (macOS Apple Silicon or Linux), an AWS profile with an IAM Identity Center sign-in, the AWS CLI v2 and Python 3. There is no Emulator mode.
> * **Run:** `./run.sh` runs the guided seven-step demo against live AWS with read-only calls, pausing between steps (`--no-pause` runs straight through). The Region of the demo profiles defaults to us-east-1; change it with `region` in `config.yaml` (there is no `--region` flag).
> * **PASS looks like:** `PASS No file under credsd's callers folder holds a key or token in the clear.`, `PASS ec2:DescribeRegions refused by AWS for the narrowed session: ...` and `PASS Demo complete.`
> * **Teardown:** `./teardown.sh` removes what this demo created (approve with Touch ID or `sudo`); `./teardown.sh --check` lists what is left and deletes nothing.
> * **More:** [Before you start](#before-you-start), [Run it](#run-it), [Cost and permissions](#cost-and-permissions)

[AWS Credential Daemon](https://github.com/aws/credential-daemon) (credsd) is an open source (Apache 2.0) local credential manager, in public preview. Instead of long-lived keys in `~/.aws/credentials`, a daemon holds your sign-in, sealed under a key in the platform keystore (the data protection keychain on macOS, TPM 2.0 on Linux; `credsd status` shows the backend in use), and hands out short-lived sessions on request. It reads the caller's identity from the kernel, records the process tree of every request (including whether an agent harness is in it), and can narrow a session to exactly what a job needs.

This demo walks through that in seven short steps with your own sign-in:

| Step | What you see |
|---|---|
| 1 | The problem: a plaintext key file (AWS's documented example key, not a real one) |
| 2 | `credsd status`: the daemon and its hardware-backed keystore |
| 3 | `creds bootstrap ... aws-idc-sso`: sign in once with IAM Identity Center |
| 4 | What is on disk: settings with no secret, sealed `.enc` files, and a search of every file under credsd's `callers` folder that finds no key or token in the clear |
| 5 | The AWS CLI using `credential_process = creds get ...`: a temporary session with an expiry |
| 6 | A session narrowed per fetch with `--policy`: `s3:ListAllMyBuckets` works, and `ec2:DescribeRegions` works with the full session but is refused for the narrowed one |
| 7 | The audit log: the process tree behind each request, and an agent flag |

There is no AWS Emulator mode: the daemon calls the real IAM Identity Center and STS, and its value (sealed storage, process tree audit) is on your machine.

## Before you start

* **credsd installed and running.** macOS Apple Silicon: the signed `.pkg` from [Releases](https://github.com/aws/credential-daemon/releases), installed for you only (`installer -pkg credsd-macos-aarch64.pkg -target CurrentUserHomeDirectory`), then open a new terminal and run `credsd status`. Linux: the archive for your architecture (`-tpm` builds use the TPM). Follow [Getting started](https://github.com/aws/credential-daemon/blob/main/docs/getting-started.md) and verify the signature as it describes. Windows is not supported yet.
* **An IAM Identity Center sign-in.** The demo reads the start URL, Region, account and role from an AWS profile you already use (`sso_profile`, default `default`), or you set them in `config.yaml`. A read-only role is ideal.
* **AWS CLI v2** and **Python 3** (the system one is fine; it is only used to print things).

## Run it

```bash
git clone https://github.com/aws-samples/sample-reinvent-recap-2026.git
cd sample-reinvent-recap-2026/R101-credsd-hardware-backed-credentials
./run.sh                  # pauses between steps; --no-pause to run straight through
./teardown.sh             # removes the demo credential (asks for Touch ID or sudo)
./teardown.sh --check     # read-only: says whether the credential and out/ exist (names only)
./teardown.sh --all --yes # same removal, reported item by item; a declined Touch ID is reported as still there
```

`./run.sh --step 4` starts at step 4 (useful once you have signed in), and `--only 6` runs one step. If you ran `./run.sh --config FILE`, pass the same `--config FILE` to `./teardown.sh`, or it targets the default credential name.

`creds remove` waits for Touch ID or `sudo creds request approve`, so teardown needs a person at the machine, also with `--all --yes`.

The demo AWS config writes the absolute path to `creds` (`command -v creds`) into `credential_process`, because the AWS docs advise it: a tool that runs the profile (an SDK app or IDE) might not use your shell's `PATH`.

## What it touches

* **credsd:** one credential, named `r101-demo` (configurable), tagged `demo=reinvent-2026-recap`. Nothing else in credsd changes. `teardown.sh` removes it; credsd requires Touch ID or `sudo` approval to remove a credential, by design. If a credential with that name already exists, step 3 reuses it (with a warning) and `teardown.sh` removes it, so pick a `credential_name` you do not already use.
* **AWS config:** a demo-only file, `out/aws-config`, used through `AWS_CONFIG_FILE` for the demo commands. Your `~/.aws/config` and `~/.aws/credentials` are not read for secrets or changed. (`aws configure get` reads the sign-in settings of `sso_profile` from your config.)
* **AWS:** read-only calls: `sts:GetCallerIdentity`, `s3:ListAllMyBuckets`, and `ec2:DescribeRegions`, once with the full session and once with the narrowed session, which is expected to be refused.

## Cost and permissions

* **Cost:** $0. The calls are free read-only API calls.
* **Permissions:** whatever your IAM Identity Center role allows; the demo needs `s3:ListAllMyBuckets` and `ec2:DescribeRegions` (step 6) and nothing that writes. Step 6 checks that the role allows `ec2:DescribeRegions` before it shows the narrowed session refusing it; without that, a refusal proves nothing. The narrowed session in step 6 can only ever be less than the role.
* **Possibly `sts:GetScopedCredentials`:** if credsd narrows the `--policy` fetch with `sts:GetScopedCredentials`, the role must allow that action too. This is not confirmed in the credsd docs; if step 6 fails with an access error on that action, add it to the role.

## Things to know

* **Preview:** credsd is a pre-release preview, released in coordination with Strands Box. Commands, configuration and on-disk formats can change between releases. This demo was tested with credsd 0.3.0.
* **What a policy does here:** the per-fetch `--policy` and a credential's boundary narrow the AWS session itself, as a scope-down policy (applied at issuance with `sts:GetScopedCredentials`; see [Scope down policies](https://docs.aws.amazon.com/IAM/latest/UserGuide/access_policies.html) in the IAM User Guide). So the limit holds whatever the caller does with those keys.
* **What it does not stop:** any process running as you, a coding agent included, can still run `creds get --credential r101-demo` without `--policy` and get your full role session. For an agent, use a dedicated agent credential with its own boundary (`--identity-type agent`), and run the agent in a sandbox such as Strands Box.
* **Agents:** the daemon walks the caller's process tree and records when a known agent harness is an ancestor, even when it does not declare itself; `--agentic` declares it explicitly. In testing, a call made from inside an AI coding agent's terminal was recorded as `signal="unreported_agent"` naming the agent binary.
* **Approvals:** changing or removing a credential, replacing a boundary and similar operations wait for Touch ID or `sudo`, because any process running as you could otherwise do them.
* **Pairs well with Strands Box:** an agent sandbox can get credentials from credsd without the secret ever entering the sandbox.

## Files

| File | What it does |
|---|---|
| `run.sh` | The seven-step guided demo |
| `policies/list-buckets-only.json` | The policy used to narrow the session in step 6 |
| `teardown.sh` | Removes the demo credential and `out/` |
| `config.example.yaml` | Credential name, Region and the IAM Identity Center sign-in settings |
| `demo-script.md` | Presenter guide |
| `tests/run-tests.sh` | Offline checks (no sign-in, no changes to credsd) |

## License

This sample is licensed under the MIT-0 License. See the [LICENSE](LICENSE) file.
