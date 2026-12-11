# R101 AWS Credential Daemon (credsd): demo script

**Length:** 6 minutes live (10 minutes setup beforehand, including one sign-in)   **Audience:** developers, platform and security teams, anyone using coding agents with AWS   **Format:** live demo, booth, security meetup

## The point (say this first)

"Most of us have an AWS key sitting in a text file that any process on our laptop can read, including the coding agent we just asked for help. AWS Credential Daemon keeps your sign-in sealed by the machine's hardware keystore, hands out short-lived sessions, can give a tool less than your full role, and writes down which process asked."

## Before you present

### What must be running or signed in

| Need | Check with | Expected |
|---|---|---|
| credsd installed and running | `credsd status` | `installed: true`, `running: true`, and a hardware backend (`data-protection-keychain` on macOS, `tpm` on Linux). Note the backend it reports: that is the one to name on stage |
| creds on your PATH | `creds --version` | `creds 0.3.0` or later. New install? Open a new terminal so `~/.local/bin` is on PATH |
| An IAM Identity Center sign-in | `aws configure get sso_account_id --profile <name>` | Your account ID (the demo reads the start URL and role from this profile; set `sso_profile` in `config.yaml`) |
| A clean terminal | `env | grep AWS_` | Nothing pointing at `~/.aws/emulator` (if you ran an Emulator demo in this window, open a new one; the scripts also clear it) |
| Touch ID or sudo | | Needed only for `./teardown.sh` (credsd asks before removing a credential) |

### Setup (10 minutes before, not on stage)

1. Get the repo: `git clone https://github.com/aws-samples/sample-reinvent-recap-2026.git && cd sample-reinvent-recap-2026/R101-credsd-hardware-backed-credentials`
2. `tests/run-tests.sh` ends with `All checks passed.`
3. **Do the sign-in now, not on stage:** `./run.sh --no-pause --only 3`. Approve the IAM Identity Center prompt in the browser within 5 minutes (the code is printed in the terminal). It creates the `r101-demo` credential. On stage, step 3 then just shows `creds list`.
4. Rehearse once: `./run.sh --no-pause`. Step 6 should show `PASS s3:ListAllMyBuckets works`, `full session: ec2:DescribeRegions works` and `PASS ec2:DescribeRegions refused by AWS for the narrowed session: UnauthorizedOperation`.

### Screen layout

One terminal, font size 18 or larger. Optionally a second window with `policies/list-buckets-only.json` open.

## The demo

`./run.sh` pauses after each step; press Enter to go on.

| Time | Step | Say | You should see |
|---|---|---|---|
| 0:00 | The point | The opening above. | |
| 0:30 | 1. The problem | "This is AWS's documented example key, but it's the shape of a lot of real laptops. Any process running as me can read it, and it never expires." | The plaintext example file |
| 1:00 | 2. The daemon | "A daemon owns the credentials now. Its master key is in the platform keystore and can't be exported." | `credsd status` with its `backend:` line (for example `data-protection-keychain` on macOS) |
| 1:30 | 3. Sign in once | "I signed in once with IAM Identity Center, before this talk. There's my credential." | `creds list` showing `r101-demo` |
| 2:00 | 4. On disk | "Here's everything credsd stores for it: settings with no secret, and one sealed file. And a search of every file under the callers folder, binary files included, finds no key or token in the clear." | The `[r101-demo]` settings, `sso_token.enc`, `PASS No file under credsd's callers folder holds a key or token in the clear.` |
| 2:45 | 5. Use it | "The AWS CLI doesn't change: one `credential_process` line. What it gets is a temporary session with an expiry." | `GetCallerIdentity` table, `access key id: ASIA...`, `expires: <time>` |
| 3:30 | 6. Hand out less | "Now the important one for agents. Same sign-in, but this fetch asks for a session narrowed to listing buckets. My role can describe Regions; the narrowed keys cannot, and AWS enforces it. One honest caveat: anything running as me can still ask credsd for the full session, so a real agent gets its own agent credential and a sandbox." | `PASS s3:ListAllMyBuckets works (N buckets)`, `full session: ec2:DescribeRegions works (N Regions)` and `PASS ec2:DescribeRegions refused by AWS for the narrowed session: UnauthorizedOperation` |
| 4:30 | 7. Audit | "Every request is logged with the process tree that made it. The second one declared itself an agent; credsd also spots known agent harnesses in the tree when they don't say so." | Two log lines: `signal=no_agent` and `signal=claim_only agentic=true`, each with `process tree: creds <- bash <- zsh` |
| 5:15 | Use cases | See talking points. | |

## Talking points

* **The so what:** no long-lived AWS secret in a file any process can read; short-lived sessions on demand; and the power to give a tool or an agent less than your full role, enforced by AWS, with a record of who asked.
* **Use cases, for example:** a developer laptop with no `~/.aws/credentials` at all; giving a coding agent a list-only or read-only session instead of your admin role; CI or automation credentials sealed by a TPM on a build host; pairing with Strands Box so an agent's sandbox never holds the secret.
* **Agents:** credsd walks the caller's process tree. In testing, a request made from inside an AI coding agent's terminal was recorded as `unreported_agent` with the agent's binary named, without the agent saying anything.
* **Things to know:** credsd is a public preview (pre-release), so commands and formats can change between releases. Windows is not supported yet. Removing or replacing a credential needs Touch ID or `sudo`, because anything running as you could otherwise do it.

## Reset between runs

Nothing to reset: the demo only reads. Run `./run.sh --step 4` to go again without the sign-in step. If the session has lapsed (`creds list` shows it expired), run `./run.sh --only 3` and sign in again.

## Teardown (after the event)

```bash
./teardown.sh        # removes the r101-demo credential; approve with Touch ID or sudo
./teardown.sh --check        # read-only: lists whether the credential exists
./teardown.sh --all --yes    # same removal, reported item by item; still waits for Touch ID or sudo
./teardown.sh --config FILE  # if you ran ./run.sh --config FILE
```

Cost: $0 (read-only API calls). Nothing is created in AWS.

## If something goes wrong

| Symptom | Likely cause | Fix |
|---|---|---|
| `Could not find an IAM Identity Center start URL and Region` | The profile has no SSO settings, or the shell points `AWS_CONFIG_FILE` at another file | Set `sso_profile`, or `start_url` and `sso_region`, in `config.yaml`; open a new terminal |
| `auth timed out: SSO authentication timed out after 5 minutes` | The browser approval wasn't completed | Run `./run.sh --only 3` again and approve within 5 minutes (use the printed link if no tab opens) |
| `creds: command not found` | New install, old terminal | Open a new terminal, or add `~/.local/bin` to PATH |
| Step 6: `list-buckets failed` | The role cannot list buckets, or the policy path is wrong | Use a role with `s3:ListAllMyBuckets`; check `out/aws-config` |
| Step 6: `Your role itself does not allow ec2:DescribeRegions` | The role has no EC2 read access, so the refusal would prove nothing | Use a role that allows `ec2:DescribeRegions` (for example ReadOnlyAccess) |
| Step 6: refused, but not with a permission error | The narrowed fetch failed (for example an expired session) | `creds list`; sign in again with `./run.sh --only 3` |
| Step 7 shows no lines, or `could not read the log` | The log is elsewhere, or credsd wrote nothing new | `credsd status` shows the data dir; the log is `credsd.log` there. Step 7 prints only lines appended during the step |

## Questions you may get

* **Is it open source?** Yes, Apache 2.0, on GitHub at aws/credential-daemon.
* **Does it replace IAM Identity Center?** No. It keeps the sign-in you already use and seals it; IAM Identity Center, IAM users, Roles Anywhere, web identity and AWS Sign-In are all supported sources.
* **Can an agent just call `creds get` itself?** Yes, as any process running as you can, and without `--policy` it gets your full role. The narrowed profile limits those keys, not what the agent can ask for. The real control is a dedicated agent credential with its own boundary (`--identity-type agent`) plus a sandbox such as Strands Box. Every request is still recorded, and there is no file of long-lived secrets to steal.
* **Where is the master key?** In the platform keystore: the data protection keychain on macOS, the TPM on Linux (`credsd status` shows which one). It cannot be exported or backed up.
