# R095 AWS Continuum for software supply chain: stop a package before it installs

This is sample code, for non-production usage. You should work with your security and legal teams to meet your organizational security, regulatory and compliance requirements before deployment.

<p align="center"><a href="video/r095-continuum-supply-chain.mp4"><img src="video/r095-continuum-supply-chain-poster.jpg" alt="Play the R095 video: AWS Continuum for software supply chain: stop a package before it installs (68 s, no sound)" width="480"></a></p>

**Video:** [r095-continuum-supply-chain.mp4](video/r095-continuum-supply-chain.mp4), 68 seconds, no sound. GitHub offers it as a download; open it in any video player. Scenes and sources: [video/README.md](video/README.md).

> **Quick start**
>
> * **Shows:** AWS Continuum for software supply chain (preview): `cscf npm install` checks each package as npm downloads it, a custom policy blocks one harmless package, and an exception lets it through.
> * **Needs:** Node.js 22+ and the AWS CLI v2 for both modes; Docker running and signed in for the Emulator; a signed-in AWS session with access to the Continuum preview for live AWS.
> * **Run:** `./run.sh --emulator` rehearses the fail open / fail closed part with no account. Live AWS: `./run.sh --real-aws` (asks first; Region defaults to us-east-1; override with `--region`). `./run.sh` with no mode prints the usage and exits.
> * **PASS looks like:** `PASS exit code 1 (blocked)` and `PASS Rehearsal done. Run ./run.sh --real-aws for the real verdicts.` (Emulator); `PASS is-odd is not in node_modules`, then `PASS is-odd is in node_modules` after the exception (live AWS).
> * **Teardown:** `./teardown.sh` removes what this demo created; `./teardown.sh --check` lists what is left and deletes nothing.
> * **More:** [Run it](#run-it), [Cost and permissions](#cost-and-permissions), [Things to know](#things-to-know)

AWS Continuum for software supply chain checks every package your package manager downloads against the AWS baseline of known malicious packages and your own custom policy, and stops the ones it denies before they land in your project. The open-source client **cscf** (`AWS-Continuum/continuum-supply-chain-firewall`) sits in front of the command you already run (`npm`, `pip`, `cargo`, `gem`, `go`, `mvn`, `dotnet`) and asks the hosted decision service for a verdict on each package. The service is in preview.

This demo runs `cscf npm install` four ways: a normal install of `express` (every package checked and allowed), a custom policy that denies one harmless package (the install stops with exit code 1 and nothing is written), an exception that lets the same package through, and an unreachable decision service with and without `CSCF_FAIL_CLOSED=1`.

| Mode | Command | Needs | What you see |
|---|---|---|---|
| Real AWS | `./run.sh --real-aws` | AWS sign-in, Node 22+, access to the Continuum preview | All four steps against the real service: real verdicts, a real policy block, a real exception |
| AWS Emulator | `./run.sh --emulator` | Docker (signed in), Node 22+ | Which Continuum calls the Emulator has (none implemented yet), and cscf's fail open / fail closed behaviour with no verdict. No account, $0 |

## Run it

```bash
git clone https://github.com/aws-samples/sample-reinvent-recap-2026.git
cd sample-reinvent-recap-2026/R095-continuum-supply-chain
./tests/run-tests.sh          # offline checks
./run.sh --emulator           # rehearse the fail open / closed part, no account
aws sso login                 # or however you sign in
./run.sh --real-aws           # asks before creating anything
./teardown.sh                 # removes the policy and exception (and the cscf cache)
./teardown.sh --check         # read-only: lists what exists, deletes nothing
./teardown.sh --all --yes     # removes everything and reports each item
./verify.sh                   # real AWS: the whole story with assertions, then teardown
```

`run.sh` installs cscf 1.0.1 into `~/.cache/sample-reinvent-recap-2026/r095-cscf` (outside the repo) the first time, with `npm install --ignore-scripts`, and reinstalls when `cscf_version` in the config changes. Every run then checks the client with `npm audit signatures` (registry signature and provenance attestation) and stops if that check fails. The package declares `engines.node >=18`; the demo asks for Node 22 or newer because Node 20 is past upstream end of life. Copy `config.example.yaml` to `config.yaml` to change the Region, the package the policy denies, or the name prefix.

What a real run looked like on 7 December 2026 (us-east-1, account output trimmed):

```
$ cscf npm install express
added 65 packages in 4s
PASS exit code 0
  pkg:npm/express@5.3.0   ALLOW   NO_DENY_MATCH
  pkg:npm/accepts@2.0.0   ALLOW   NO_DENY_MATCH

$ ./policy.sh create-policy
PASS Created policy r095-deny-package (ebb1058d...): denies npm package 'is-odd' (rule deny-named-package, ENFORCE)
$ cscf npm install is-odd
 WARN BLOCK pkg:npm/is-odd@3.0.1 — denied by the verdict service: POLICY_RULE_MATCHED (decision fca11c4c...)
cscf: ⛔ blocked 1 package(s):
    • pkg:npm/is-odd@3.0.1 — denied by the verdict service: POLICY_RULE_MATCHED (decision fca11c4c...)
PASS exit code 1 (blocked)
PASS is-odd is not in node_modules
PASS package.json has no dependencies

$ ./policy.sh create-exception
$ cscf npm install is-odd
added 2 packages in 2s
PASS exit code 0
PASS is-odd is in node_modules

$ cscf npm install is-number     # verdict service unreachable
cscf: ⚠ 1 package(s) were installed WITHOUT a verdict (not protected):
cscf: exiting 3 because the install succeeded but was not fully verified
$ CSCF_FAIL_CLOSED=1 cscf npm install is-number
cscf: ⛔ blocked 1 package(s):
PASS exit code 1 (blocked)
```

## How it works

| Piece | Created by | Why |
|---|---|---|
| Supply chain policy `r095-deny-package` | `policy.sh create-policy` | One `ENFORCE` rule, `PACKAGE_IDENTITY MATCHES npm/is-odd`, so any version of that package is denied. Tagged `demo=reinvent-2026-recap` |
| Policy exception `r095-allow-package` | `policy.sh create-exception` | Suppresses that rule for that package for 1 day (the API needs an expiry, at most 365 days) |
| cscf client | `lib.sh` (`ensure_cscf`) | `npm install` of the pinned client into a cache folder outside the repo |

Each `cscf npm install` is a package-manager run that cscf proxies. For every package npm downloads, cscf calls `continuum:CreatePackageDecision` with the package URL (`pkg:npm/is-odd@3.0.1`) and acts on the verdict. The account's decision history is readable with `aws continuum list-package-decisions` (`./policy.sh status` shows the latest entries for the demo package).

The policy request, verified against AWS while building this demo:

```json
{"name": "r095-deny-package",
 "rules": [{"ruleId": "deny-named-package", "enforcementMode": "ENFORCE",
   "denyWhen": {"allOf": [{"signal": "PACKAGE_IDENTITY", "operator": "MATCHES",
     "value": {"packageIdentity": {"ecosystem": "npm", "name": "is-odd"}}}]}}]}
```

Other signals a rule can test include `KEV` and `INSPECTOR_SEVERITY`. Known malicious packages are handled by a separate service-managed baseline policy (read it with `aws continuum get-supply-chain-managed-policy`), not by a rule in your own policy. Also, `enforcementMode: AUDIT` records a match without blocking (cscf lists those at the end of a run). Deployment is plain AWS CLI in `policy.sh`; no CloudFormation or CDK is involved.

## Cost and permissions

* **Cost:** USD 0.0004 per package evaluation ([pricing](https://aws.amazon.com/continuum/pricing/)). One full run is about 75 evaluations (65 for `express`, a few for the others), roughly USD 0.03. The pricing page lists a 30 day free trial per account, so a new account may pay nothing. Nothing keeps running. Emulator mode is $0.
* **Permissions:** the operator who runs the demo needs the policy below (replace `REGION` and `ACCOUNT`, for example `123456789012`). Create and list authorize on `supply-chain-policy/*` and `supply-chain-policy-exception/*`; delete authorizes on the resource ID. Decision actions support only `*`. `ListSupplyChainPolicies` also returns the service-managed baseline.

  ```json
  {
    "Version": "2012-10-17",
    "Statement": [
      {"Sid": "Installs", "Effect": "Allow",
       "Action": ["continuum:CreatePackageDecision", "continuum:ListPackageDecisions"], "Resource": "*"},
      {"Sid": "DemoPolicyAndException", "Effect": "Allow",
       "Action": ["continuum:CreateSupplyChainPolicy", "continuum:ListSupplyChainPolicies", "continuum:DeleteSupplyChainPolicy",
                  "continuum:CreateSupplyChainPolicyException", "continuum:ListSupplyChainPolicyExceptions", "continuum:DeleteSupplyChainPolicyException"],
       "Resource": ["arn:aws:continuum:REGION:ACCOUNT:supply-chain-policy/*",
                    "arn:aws:continuum:REGION:ACCOUNT:supply-chain-policy-exception/*"]},
      {"Sid": "WhoAmI", "Effect": "Allow", "Action": "sts:GetCallerIdentity", "Resource": "*"}
    ]
  }
  ```

  A CI role that only runs `cscf` installs needs just `continuum:CreatePackageDecision` on `*`; keep it separate from the operator role. Tags on create are authorized through `aws:RequestTag` and `aws:TagKeys`; the service authorization reference also lists `continuum:TagResource` for create, so add it if a tag condition denies the call. The demo ran with an administrator role; this policy follows the AWS documentation and was not tested on its own.

## Things to know

* **Preview and Regions:** in preview in us-east-1, us-west-2 and eu-central-1. The demo ran in us-east-1 on an account that needed no extra sign-up: `aws continuum list-supply-chain-policies` worked straight away and returned the service-managed policy `aws-malicious-package-baseline`.
* **One customer managed policy per account and Region.** If the account already has one with another name, `run.sh` and `policy.sh create-policy` stop before changing anything. Use another Region or account.
* **The demo policy is account-wide.** While `r095-deny-package` exists it denies `is-odd` for every cscf user in the account and Region, not only this shell. `run.sh` deletes a leftover policy or exception with the demo's names before it starts, and the prompt says so. If a real-AWS run fails, `--cleanup` runs the teardown; without it the script prints the teardown command.
* **npm's cache bypasses cscf.** cscf only sees packages npm downloads. A package already in `~/.npm` installs without a verdict. The demo gives every run a fresh npm cache and a fresh copy of the sample app, and on your own machine you would run `npm cache clean --force` or use `npm ci` in CI with an empty cache.
* **Fail open by default.** When no verdict is available the package installs, is listed as unverified and cscf exits 3. Set `CSCF_FAIL_CLOSED=1` in CI or anywhere an unverified package must not install. Missing or rejected AWS credentials always block, whatever the setting.
* **Don't aim `AWS_ENDPOINT_URL` at a dead address to simulate an outage with a real login.** The override also applies to the credential lookup, so cscf reports an authentication failure and blocks everything. The demo uses dummy static credentials for that step so cscf gets as far as the verdict call.
* **Emulator:** the `continuum` API is present but every operation answers `NotImplemented` (`ListSupplyChainPolicies`, `CreatePackageDecision`, `GetSupplyChainManagedPolicy`, `ListPackageDecisions`, `CreateSupplyChainPolicy` and `ListSupplyChainPolicyExceptions` were probed). cscf does honour `AWS_ENDPOINT_URL`, but the Emulator's `https://127.0.0.1` endpoint is not usable for it, so it gets no verdict. Emulator mode therefore shows only the no-verdict behaviour.
* **Never install a real malicious package for a demo.** The policy block uses a harmless package, so the demo is safe to run on any machine.
* The demo does not show the AWS baseline blocking a known malicious package, because the documentation lists no safe test package for it.

## Files

| File | Purpose |
|---|---|
| `run.sh` | The demo (`--real-aws`, `--emulator`, `-h`) |
| `policy.sh` | Create, show and delete the policy and exception |
| `verify.sh` | Real-AWS run with assertions, then teardown and a leftovers check |
| `teardown.sh` | Deletes the exception and policy, stops the Emulator, removes scratch copies and the cscf cache |
| `lib.sh` | Config, request bodies, cscf install and the per-run fresh-cache install helper |
| `config.example.yaml` | Every setting, with defaults |
| `sample-app/package.json` | The empty project each install runs in (copied to a temp folder per run) |
| `tests/run-tests.sh` | Offline checks: syntax, request shapes, config parsing |
| `demo-script.md` | Presenter guide |

## Tests

```bash
./tests/run-tests.sh      # ends with "All checks passed."
./verify.sh               # real AWS, about USD 0.03
```

## License

This sample is licensed under the MIT-0 License. See the [LICENSE](LICENSE) file.
