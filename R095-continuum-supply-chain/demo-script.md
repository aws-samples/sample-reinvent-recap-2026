# R095 AWS Continuum for software supply chain: demo script

**Length:** 5 minutes live (10 minutes setup beforehand)   **Audience:** app developers, platform and DevSecOps teams, AI coding agent users   **Format:** booth / live demo

## The point (say this first)

Continuum for software supply chain checks every package an install pulls in, and stops a denied one before anything is written to your project. The audience sees `cscf npm install` stop on a package with exit code 1, and the same command pass once an exception exists.

## Before you present

### What must be running or signed in

| Need | Check with | Expected |
|---|---|---|
| AWS signed in | `aws sts get-caller-identity` | Your account ID |
| Preview access and Region | `aws continuum list-supply-chain-policies --region us-east-1` | JSON with the policy `aws-malicious-package-baseline` (an access error means no preview access) |
| Node 22+ and npm | `node --version` | v22 or newer |
| Docker (only for the rehearsal) | `docker info` | Server section prints |
| Fresh state | `./policy.sh status` | No `r095-` policy or exception listed |

### Setup (10 minutes before)

1. `cp config.example.yaml config.yaml` and set `region` and `profile` if needed.
2. Run `./tests/run-tests.sh`. It ends with `All checks passed.`
3. Dry run: `./run.sh --real-aws --yes --cleanup`. It ends with `PASS Teardown done.` (the first run installs cscf, about 5 seconds).
4. For typing `cscf` by hand on stage, put the client on your PATH (step 3 installed it): `export PATH="$HOME/.cache/sample-reinvent-recap-2026/r095-cscf/node_modules/.bin:$PATH"`. `--cleanup` keeps the client; a plain `./teardown.sh` removes it.

### Screen layout

One terminal, large font, in `R095-continuum-supply-chain/`. A second tab open on `./policy.sh status` is useful for showing the decisions.

## The demo

Run `./run.sh --real-aws --yes` to play all steps, or type the commands below one at a time. Each `cscf` command runs in a clean copy of the sample app (`./run.sh` does that for you).

| Time | Step | Say | Run | You should see |
|---|---|---|---|---|
| 0:00 | Open | "cscf is an open-source client. It runs your normal install command and asks AWS about each package." | `cscf --version` | `cscf 1.0.1` |
| 0:30 | Normal install | "Express pulls in about 65 packages. Each one is checked as npm downloads it." | `cscf npm install express` | `added 65 packages`, exit 0 |
| 1:00 | The decisions | "Every check is a decision you can read back." | `aws continuum list-package-decisions --max-items 3` | `pkg:npm/express@5.3.0 ... ALLOW NO_DENY_MATCH` |
| 1:30 | Add a policy | "Now my own rule: this package is not allowed here." | `./policy.sh create-policy` | `PASS Created policy r095-deny-package ... denies npm package 'is-odd'` |
| 2:00 | Blocked install | "Same command. It stops before anything is written." | `cscf npm install is-odd; echo "exit=$?"; ls node_modules` | `WARN BLOCK pkg:npm/is-odd@3.0.1 — denied ... POLICY_RULE_MATCHED`, `exit=1`, no `node_modules` |
| 3:00 | Exception | "A team can allow one package for one rule, with a reason and an expiry." | `./policy.sh create-exception` | `PASS Created exception r095-allow-package` |
| 3:30 | Passes now | "Same command again." | `cscf npm install is-odd; echo "exit=$?"` | `added 2 packages`, `exit=0` |
| 4:00 | Fail open or closed | "If AWS can't be reached, the default lets installs through and tells you. In CI, turn that around." | `./run.sh --emulator` (or show the fail open and fail closed block of the real run) | `exiting 3 because the install succeeded but was not fully verified`, then `blocked ... exit code 1` with `CSCF_FAIL_CLOSED=1` |
| 4:45 | Close | Use-case ideas (below) | | |

For the blocked and passing installs on stage, start from an empty npm cache (`export npm_config_cache=$(mktemp -d)`) and an empty folder with a `package.json` (`echo '{}' > package.json`). npm's cache bypasses cscf (see below).

## Talking points

* The check happens at install time, so a malicious package never reaches your project, your CI runner or your laptop. The block is in the package manager's own output (HTTP 403), so developers see it where they work.
* Use case: a platform team that wants one policy for every build in the organisation, for example "deny this version range of a library while a fix is pending", with exceptions that expire.
* Use case: an AI coding agent that runs `npm install` on its own. Put `cscf` in front of the command and the agent's installs are checked too.
* Use case: CI with `CSCF_FAIL_CLOSED=1`, so a build never installs a package nobody could verify.
* Things to know: the service is in preview (us-east-1, us-west-2, eu-central-1), so plan the rollout around that. Packages already in npm's cache are not checked, so use a clean cache in CI.

## Reset between runs

```bash
./policy.sh delete-exception
./policy.sh delete-policy
```

Each `run.sh` run starts by removing any leftovers by itself, and every install runs in a throwaway folder.

## Teardown (after the event)

```bash
./teardown.sh --yes
./teardown.sh --check        # read-only: lists what exists
./teardown.sh --all --yes    # same removal, reported item by item
```

It deletes the exception and policy, stops the Emulator on your port, and removes the cscf cache. Cost if left in place: nothing runs, so there is no ongoing charge; package checks cost USD 0.0004 each when they happen.

## If something goes wrong

| Symptom | Likely cause | Fix |
|---|---|---|
| `aws continuum` is not a command | AWS CLI is too old | Update to a recent AWS CLI v2 |
| Access error on `list-supply-chain-policies` | No preview access in this account or Region | Use us-east-1, us-west-2 or eu-central-1 and an account with preview access, or show the recorded run in the README |
| The blocked install succeeds | Package was in npm's cache, so cscf never saw the download | Use a fresh npm cache (`npm_config_cache=$(mktemp -d)`) or `./run.sh` |
| Everything is blocked, exit 1 | AWS credentials expired or rejected (cscf always blocks on this) | Sign in again (`aws sso login`) |
| Exit 3 on a normal install | No verdict (network or throttling) | Check the network and Region, rerun, or set `CSCF_FAIL_CLOSED=1` to stop on it |
| Exception exists but package is still denied | Exception names a different rule or package, or has expired | `./policy.sh status`; recreate with `./policy.sh create-exception` |
| `--emulator` can't start | Docker not running or not signed in | Start Docker Desktop, run `docker info` |

## Questions you may get

* **Does it block known malicious packages by default?** The service checks every package against the AWS baseline of known malicious packages (the service-managed policy `aws-malicious-package-baseline`) plus your custom policy.
* **Which package managers?** npm and npx, pip, Cargo, RubyGems, Go modules, Maven, and NuGet (Linux only). See the [cscf README](https://github.com/AWS-Continuum/continuum-supply-chain-firewall).
* **What does it cost?** USD 0.0004 per package evaluation. See the [pricing page](https://aws.amazon.com/continuum/pricing/).
* **Does it check git dependencies?** Not today: npm, pip and Cargo dependencies installed from a Git repository are not verified, but their registry dependencies are.
