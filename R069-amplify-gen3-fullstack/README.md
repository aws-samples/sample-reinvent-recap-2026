# R069 The new AWS Amplify: hosting, a PostgreSQL database and sign-in, in one service

This is sample code, for non-production usage. You should work with your security and legal teams to meet your organizational security, regulatory and compliance requirements before deployment.

<p align="center"><a href="video/r069-amplify-gen3-fullstack.mp4"><img src="video/r069-amplify-gen3-fullstack-poster.jpg" alt="Play the R069 video: The new AWS Amplify: hosting, a PostgreSQL database and sign-in, in one service (66 s, no sound)" width="480"></a></p>

**Video:** [r069-amplify-gen3-fullstack.mp4](video/r069-amplify-gen3-fullstack.mp4), 66 seconds, no sound. GitHub offers it as a download; open it in any video player. Scenes and sources: [video/README.md](video/README.md).

> **Quick start**
>
> * **Shows:** the new AWS Amplify (`aws amplifygen3`) running hosting, PostgreSQL and sign-in locally; the audience sees Alice and Bob send the same Data API request and each get only their own notes, while an anonymous caller gets `42501`.
> * **Needs:** Docker running, AWS CLI v2 with `amplifygen3`, Node.js 18+, `curl`, `jq`, `rsync`. No AWS account (the first run pulls about 1.5 GB of images).
> * **Run:** `./run.sh` (local, the default; no Region involved), or `./run.sh --keep` to leave the notes app on `http://localhost:3000` for a click-through. The cloud deploy is optional and manual: its URL and sign-up are public, so read [Cloud deploy](#cloud-deploy-optional-run-it-yourself-in-a-demo-account) first.
> * **PASS looks like:** `PASS Row-level security: the same API call returned different rows per user, none shared.`
> * **Teardown:** `./teardown.sh` removes what this demo created; `./teardown.sh --check` lists what is left and deletes nothing. After a cloud deploy: `./teardown.sh --cloud`.
> * **More:** [Run it in 5 minutes](#run-it-in-5-minutes-local-no-account), [How it works](#how-it-works), [Cost](#cost), [Things to know](#things-to-know)

The new AWS Amplify (the `aws amplifygen3` commands in the AWS CLI) hosts a web app and gives it a backend: a PostgreSQL database with a generated Data API (PostgREST-compatible, at `/rest/<table>`), email and password or social sign-in (at `/auth`), and SQL migrations that live in the repo next to the app. Row-level security in Postgres decides which rows each signed-in user gets. The same project also runs offline: `aws amplifygen3 local run` starts the whole backend on your machine in Docker, with no AWS account.

This demo is a tiny notes app. One SQL migration creates a `notes` table with row-level security, and two users, Alice and Bob, call the **same** Data API request and each get only their own notes. An anonymous caller gets nothing at all.

| Mode | Command | Needs | What you see |
|---|---|---|---|
| Local (default) | `./run.sh` | Docker (running), AWS CLI v2 with `amplifygen3`, Node.js 18+, `jq`, `rsync` | The local stack (gateway, Postgres, auth, Mailpit) in Docker, the migration applied, two users signed up, each seeing only their own rows. No AWS account |
| Local, kept running | `./run.sh --keep` | Same | The same, then the notes app at `http://localhost:3000` and the local console at `http://localhost:54323` to click through |
| Cloud deploy (optional) | run it yourself, see [Cloud deploy](#cloud-deploy-optional-run-it-yourself-in-a-demo-account) | A demo AWS account | A live URL with its own database and sign-in. **Not run by this demo** |

Read more: [Reintroducing AWS Amplify for web apps](https://aws.amazon.com/about-aws/whats-new/2026/11/reintroducing-aws-amplify-for-web-apps/), and the CLI help: `aws amplifygen3 help`, `aws amplifygen3 local help`.

## Run it in 5 minutes (local, no account)

```bash
git clone https://github.com/aws-samples/sample-reinvent-recap-2026.git
cd sample-reinvent-recap-2026/R069-amplify-gen3-fullstack
./run.sh --keep          # stage, start the stack, apply the migration, run the two-user check
open http://localhost:3000        # the notes app: sign up, add a note, sign in as someone else
open http://localhost:54323       # the local console (tables, rows, users)
./teardown.sh            # stop everything and delete the local data
./teardown.sh --check    # read-only: list what exists (containers, volumes, networks, dev server, staged folders, and the cloud app when AWS credentials answer), or say nothing is left
./teardown.sh --all --yes  # same as teardown, plus --cloud, plus removes leftover amplify_r069-* Docker objects that run.sh recorded as its own, no prompts
```

The first run pulls two images (the local backend, about 1.3 GB, and Mailpit). The CLI verifies the backend image's signature before it runs it.

Output from a real run on 8 December 2026 (local backend image 1.2.1, trimmed):

```
==> Staging the project in /Users/<you>/.cache/sample-reinvent-recap-2026/R069-work (outside the repo)
==> Starting the local stack and the notes app (the first run pulls about 1.5 GB of images)
|||  20261207000000_create_notes                  |||        (migration list: applied yes)
==> Signing in two users on http://localhost:3001
signed up alice@example.com
signed up bob@example.com
==> Each user adds a note
==> Same request for both: GET /rest/notes?select=id,body,owner_id&order=id

alice@example.com sees 1 note(s):
  #1  Alice: buy oat milk

bob@example.com sees 1 note(s):
  #2  Bob: book the re:Invent hotel
==> Without a sign-in (publishable key only, role anon)
  {"code":"42501","details":null,"hint":"The current role has no SELECT privilege on public.\"notes\". ..."}

PASS Row-level security: the same API call returned different rows per user, none shared.
```

The same table read as the database admin (which bypasses row-level security) shows both rows, each with its owner:

```
$ aws amplifygen3 local db query "select id, owner_id, body from public.notes order by id"
[{"id": "1", "owner_id": "cPTLBsw4hQbbI8MfCUEBknVPOQ9qNclN", "body": "Alice: buy oat milk"},
 {"id": "2", "owner_id": "CEHFV2xzgCTwB5WJkaURccHE3v11ZgCw", "body": "Bob: book the re:Invent hotel"}]

$ aws amplifygen3 local db lint --level error
[]

$ aws amplifygen3 local status
{"local":"running","endpoint":"http://localhost:3001","gui_url":"http://localhost:54323",
 "services":{"gateway":"healthy","db":"healthy","auth":"healthy"},"mail":"running"}
```

## How it works

* **The migration** (`migrations/20261207000000_create_notes.sql`) creates `public.notes` with `owner_id text not null default auth.uid()`, turns on row-level security, grants the table to `authenticated` only (not `anon`), and adds one policy per operation, each pinned to `owner_id = (select auth.uid())`. Update has both `using` and `with check`, so a user cannot move a note to someone else. `aws amplifygen3 local run` applies it, and so would a cloud deploy.
* **Sign-in** is the backend's `/auth` API: `POST /auth/sign-up/email`, `POST /auth/sign-in/email` (sets a session cookie), and `GET /auth/token`, which exchanges the cookie for a 15-minute JWT.
* **The Data API** is `GET|POST /rest/notes`, PostgREST syntax, with the publishable key in an `apikey` header and the user's JWT as `Authorization: Bearer`. Locally the publishable key is `hpk_v1.local`.
* **The app** (`app/`) is one HTML page and a 30-line Node.js dev server with no dependencies. `local run` starts it with `AMPLIFY_BACKEND_URL` and `AMPLIFY_BACKEND_PUBLISHABLE_KEY` and trusts its origin for sign-in. The page signs up, signs in, lists and adds notes with plain `fetch`. A real app would use the SDK packages `local init` can install (`@aws-amplifygen3/backend-client-js` and friends), which keep the session and refresh the JWT for you; this demo skips them to stay dependency-free.
* **`scripts/two-users.sh`** does the same thing with `curl` and `jq`, so you can show the calls on screen. It also fails unless the anonymous call gets `42501`, and unless Bob's `PATCH` and `DELETE` on Alice's note change nothing. Those two checks print their own lines (`PATCH -> []`, `DELETE -> []`) and stop the script with `ERROR` when they fail; the final `PASS` line names only the per-user rows. They were added after the run shown above and passed in the local and cloud runs of 11 December 2026. That path is the verified one; the browser page was served (HTTP 200) in the verified run but not clicked through, so try a sign-up in the browser before you present it.

`run.sh` stages a copy of the project in `~/.cache/sample-reinvent-recap-2026/R069-work/run-<timestamp>` and runs the stack from there. The CLI writes `.secrets/` (the local database password) and `amplify.local.json` into the project folder, and bind-mounting a cloud-synced folder (OneDrive here) into Docker can hang. Each fresh start uses a new run folder, because Docker Desktop can refuse to mount a host path that was deleted and created again.

## Cloud deploy (optional, run it yourself in a demo account)

The scripts never run it. Use the scoped role described under [Permissions](#permissions). `aws amplifygen3 create` (or a first `deploy`) turns on the new Amplify in that account, so use a demo account, not a shared or production one. In the run of 11 December 2026 (us-west-2), `create` made, besides the app:

* one IAM role per environment, `Amplify-r069-notes-preview-role-<suffix>` and `Amplify-r069-notes-production-role-<suffix>`, with no permissions boundary. `app delete` removes them.
* the account-wide service role `service-role/AmplifyGen3ServiceRole`, if the account did not have it yet. Every Amplify Gen 3 app in the account uses it, and `app delete` keeps it.
* the log groups under `/aws/amplifygen3/r069-notes/` (build, database and access logs) once you deploy. `app delete` keeps them too.

From a copy of this folder:

```bash
export AWS_PROFILE=YOUR_PROFILE             # the scoped operator role in the demo account
export AWS_REGION=us-west-2                 # or YOUR_AWS_REGION, one where Amplify is offered
export AWS_AMPLIFY_TELEMETRY=0              # same as run.sh: no usage data
aws sts get-caller-identity                 # the demo account you expect
aws amplifygen3 app list --region "$AWS_REGION" # "No apps found in this account and region." in a new account
aws amplifygen3 create --name r069-notes --region "$AWS_REGION"
aws amplifygen3 deploy --region "$AWS_REGION"   # preview environment by default; builds with npm run build
aws amplifygen3 env list --app r069-notes --region "$AWS_REGION"   # the preview URL
aws amplifygen3 migration list --app r069-notes --region "$AWS_REGION"   # was the migration applied?
# the two-user check against the cloud: url and key come from the deployed /config.json
CFG="$(curl -s https://YOUR_PREVIEW_URL/config.json)"
R069_API="$(jq -r .url <<<"$CFG")" R069_KEY="$(jq -r .key <<<"$CFG")" scripts/two-users.sh
# when you are done
./teardown.sh --cloud                        # app delete, then the /aws/amplifygen3/r069-notes/* log groups
./teardown.sh --check                        # read-only: says what is left, local and in AWS_REGION
```

`scripts/two-users.sh` reads the publishable key from `R069_KEY` and falls back to the local stack's `hpk_v1.local`. Set `user_password` in `config.yaml` before a cloud run: the default password is in this repo.

`./teardown.sh --cloud` deletes only the app named `r069-notes` (`aws amplifygen3 app delete --app r069-notes --yes`), checks it is gone, then deletes the log groups whose names start with `/aws/amplifygen3/r069-notes/`, and reports any environment role still there. It does not delete `AmplifyGen3ServiceRole`, because another app may use it; it prints it as kept. `./teardown.sh --cloud --delete-service-role` deletes that role too, but only when `aws amplifygen3 app list` finds no app in `AWS_REGION`, or in every region listed in `R069_AMPLIFY_REGIONS` (space-separated; list each region where you use Amplify). The next `create` makes the role again. Deleting it needs `iam:DetachRolePolicy` and `iam:DeleteRole`, which the operator policy does not grant, so an admin runs that step.

**The deployed URL is public, and so is sign-up.** Anyone who finds the preview URL can create an account. Email verification is off, so a sign-up for an address that already has an account is refused with `USER_ALREADY_EXISTS_USE_ANOTHER_EMAIL`, which tells a stranger which emails are registered. For a demo, either turn on access control for `preview` (set up an identity provider with `aws amplifygen3 access-control edit --type team|oidc`, which needs `amplifygen3:PutIdentityProviderConfig` added to the operator policy, then `aws amplifygen3 access-control enable`), or delete the app right after you present it.

Things to know when you do it:

* `app/build.js` writes `dist/config.json` from `AMPLIFY_BACKEND_URL` and `AMPLIFY_BACKEND_PUBLISHABLE_KEY` at build time. The cloud build set both in the run of 11 December 2026.
* `app delete` deletes every environment's database with all rows and users, with no final snapshot. Integrations, the log groups under `/aws/amplifygen3/<app>/` and `AmplifyGen3ServiceRole` are kept.
* The Region must be one where Amplify is offered; elsewhere the CLI answers `Amplify is not available in the <region> Region.`
* `amplify.jsonc` has no response-headers setting, so the static build sends no Content-Security-Policy. The local dev server sets `nosniff`, `X-Frame-Options: DENY` and `Referrer-Policy: no-referrer`; a CSP would have to allow the backend URL in `connect-src`.

## Cost

* Local mode: $0. Everything runs in Docker on your machine.
* Cloud deploy (if you run it): check the [AWS Amplify pricing page](https://aws.amazon.com/amplify/pricing/) for the current plans. Coverage of the launch describes a free Basic plan for a small number of apps and backends, where usage past the allowance pauses resources instead of billing; confirm that before you rely on it.

## Permissions

* Local mode: none. The `local` commands make no AWS calls (the local stack only checks that admin requests are signed, with any placeholder credentials).
* Cloud deploy: run `create` and `deploy` with a role that holds only [`docs/operator-policy.json`](docs/operator-policy.json), not an administrator role. That policy is **scoped, not least privilege**. Every environment role Amplify creates carries `PowerUserAccess`, and the `deploy.install` and `deploy.build` commands in `amplify.jsonc`, which the operator controls, run with the whole role. Without a limit, whoever holds the policy is close to a power user in the account.
  * The policy allows the `amplifygen3` actions on the one app `r069-notes`, IAM actions on only the roles listed below, passing those roles to `amplifygen3.amazonaws.com` only, deleting the app's log groups, and two read-only lists for `teardown.sh --check` (`iam:ListRoles` and `logs:DescribeLogGroups`, which have no resource type, so they take `Resource: "*"`).
  * **The roles `create` makes cannot carry a permissions boundary.** `create` (AWS CLI 2.43.7) has no role or boundary option, and in the run of 11 December 2026 it made `Amplify-r069-notes-preview-role-<suffix>`, `Amplify-r069-notes-production-role-<suffix>` and `service-role/AmplifyGen3ServiceRole` with no boundary. An `iam:PermissionsBoundary` condition on those roles would refuse `create`, so the policy scopes them by name instead: `iam:CreateRole`, `iam:DeleteRole`, `iam:GetRole` and `iam:TagRole` on exactly `role/Amplify-r069-notes-preview-role-*` and `role/Amplify-r069-notes-production-role-*`, attach and detach of `PowerUserAccess` only on those two, and `iam:CreateRole`, `iam:GetRole` and attaching only `AmplifyGen3ServiceRolePolicy` on `role/service-role/AmplifyGen3ServiceRole`. The operator cannot delete the service role. What this leaves open: the operator can create an `Amplify-r069-notes-preview-role-<anything>` role with any trust policy and give it `PowerUserAccess`, which matches the power-user exposure the builds already have.
  * Roles you create yourself can carry the boundary. `iam:CreateRole`, `iam:DeleteRole`, `iam:AttachRolePolicy` and `iam:DetachRolePolicy` on `r069-notes-*` only work on a role that has the permissions boundary `r069-notes-boundary`, and an explicit Deny blocks removing or replacing that boundary and adding inline policies. The boundary, [`docs/permissions-boundary.json`](docs/permissions-boundary.json), allows only what the scoped permission mode needs: `amplifygen3:Connect` on this app's branches, `signin:CreateOAuth2Token`, cache refresh on this app's deployments, and writing this app's logs. To cap the builds, create one bounded role per environment (`r069-notes-preview-role`, `r069-notes-production-role`) with the trust policy from [Permissions for your app](https://docs.aws.amazon.com/amplify/latest/userguide/add-IAM-roles.html), then point each environment at its role with `aws amplifygen3 env edit --env preview --role-arn arn:aws:iam::123456789012:role/r069-notes-preview-role`.
  * The condition keys were checked against the IAM entry of the [Service Authorization Reference](https://docs.aws.amazon.com/service-authorization/latest/reference/list_awsidentityandaccessmanagementiam.html) on 11 December 2026: `iam:PermissionsBoundary` applies to `CreateRole`, `DeleteRole`, `AttachRolePolicy` and `DetachRolePolicy`, `iam:PolicyARN` to the attach and detach actions, and `iam:PassedToService` to `PassRole`. `iam:ListRoles` and `logs:DescribeLogGroups` have no resource type.
  * Setup: an admin creates `r069-notes-boundary` from `docs/permissions-boundary.json`, then the operator role with `docs/operator-policy.json`. Replace `REGION` and `ACCOUNT_ID` in both first, and check each with `aws accessanalyzer validate-policy --policy-type IDENTITY_POLICY --policy-document file://policy.json`.
  * Do not name the operator role `r069-notes-*`, `Amplify-r069-notes-*` or `AmplifyGen3ServiceRole`. The role statements match those names, so the operator could pass its own unbounded role to an Amplify environment.
  * UNVERIFIED: whether `create` and `app delete` make the IAM calls with your credentials or the service makes them. The Admin run of 11 December 2026 does not tell them apart. The policy assumes the environment roles sit at the IAM path `/`; the run showed the service role at `/service-role/` but did not show the environment roles' path.
  * The policy has not been proven with a real deploy as the operator, so try it in a demo account and add an action only if the CLI reports one missing. Server code that calls the Data API as `service_role` needs `amplifygen3:Connect`; that belongs to the app's role (the boundary allows it), not to yours.

## Things to know

* `auth.uid()` returns `text`, so the owner column is `text`. Always write `(select auth.uid())` in policies so Postgres evaluates it once per statement.
* A new table is not reachable until its migration grants it. No grant gives `42501`, as the anonymous call above shows. A grant with no matching policy gives `[]` on a read and `409 WRITE_CONFLICT` on an insert.
* `local db query` runs as `amplify_admin`, which bypasses row-level security. Test access as users through the Data API, as `two-users.sh` does.
* `aws amplifygen3 local destroy` deletes the containers and the database volume but leaves the dev server it started running; `teardown.sh` runs `local stop` first. It can also leave the stack's Docker network (`amplify_r069-notes-<suffix>_net`) behind. `run.sh` records every `amplify_r069-*` object that appears while it runs, also when it is interrupted, so `teardown.sh` reports such a leftover instead of PASS and `teardown.sh --all --yes` removes it.
* The CLI sends anonymous usage data by default. These scripts set `AWS_AMPLIFY_TELEMETRY=0`; `aws amplifygen3 telemetry disable` turns it off for good.
* AWS Emulator: the Emulator has an `amplifygen3` API model, but no published fidelity tests cover it (the published scores cover the older `amplify` and `amplifybackend` services). `emulator-probe.sh` runs `app list`, `app create`, `env list`, a prebuilt `deploy` and `app delete` against an Emulator; **it has not been run yet** (Docker was unavailable during the build), so treat `./run.sh --emulator` as a probe, not a verified mode. Hosting, the database and sign-in are data-plane behaviour that the local stack covers.

## Configure it

Copy `config.example.yaml` to `config.yaml` (git-ignored). Keys: `workdir`, `user_a_email`, `user_b_email`, `user_password`, `emulator_port`. All optional.

## Files

| File | What it does |
|---|---|
| `docs/operator-policy.json` | Scoped (not least-privilege) IAM policy for the person who runs the optional cloud deploy |
| `docs/permissions-boundary.json` | Permissions boundary every app role the operator creates must carry |
| `amplify.jsonc` | The app's Amplify config: name, environments, build, and `backend.auth` (email and password on) |
| `migrations/20261207000000_create_notes.sql` | The notes table, its grant and its row-level security policies |
| `app/index.html`, `app/server.js`, `app/build.js` | The notes page, the dev server `local run` starts, and the static build for a cloud deploy |
| `package.json` | `dev` and `build` scripts; no dependencies |
| `run.sh` | Local mode (default), `--keep`, `--emulator` (probe), `--real-aws` (prints the cloud steps) |
| `scripts/two-users.sh` | Signs up two users and shows each gets different rows from the same Data API call |
| `scripts/env.sh` | Shared setup: staging folder, config, helpers |
| `emulator-probe.sh` | Probes the `amplifygen3` control plane on AWS Emulator (not yet run) |
| `teardown.sh` | Stops the dev server, destroys the local stack and its data, removes the staged copies; `--cloud` deletes the cloud app and its log groups |
| `demo-script.md` | Presenter guide |
| `tests/run-tests.sh` | Offline checks |

## Tests

```bash
tests/run-tests.sh
```

Offline, no Docker: script syntax and bash 3.2 compatibility, `node --check` on the app, the `amplify.jsonc` shape, that the migration turns on row-level security with an owner-pinned policy for every operation and no bypass (`to anon`, `using (true)`, `security definer`), that `two-users.sh` uses the documented auth and Data API calls, the overlap check on canned data, that no default script runs a cloud `create` or `deploy`, the operator policy's role scoping, and cloud teardown against a stub `aws` (a fake account in files): `--check` deletes nothing, `--cloud` removes only `r069-notes` and its log groups, and the service role goes only with `--delete-service-role` and no app left. Ends with `All checks passed.`

## License

This sample is licensed under the MIT-0 License. See the [LICENSE](LICENSE) file.
