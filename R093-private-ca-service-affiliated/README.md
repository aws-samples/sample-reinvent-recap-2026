# R093 AWS Private CA service-affiliated mode

This is sample code, for non-production usage. You should work with your security and legal teams to meet your organizational security, regulatory and compliance requirements before deployment.

AWS Private CA has a third operating mode, `SERVICE_AFFILIATED` (generally available since 1 December 2026). A service-affiliated CA is a private CA in your account that one AWS service can request certificates from, and only for the resources you associate with the CA. The CA record carries the affiliation (`UsageMode` and `ServiceAffiliation` in `DescribeCertificateAuthority`), and the service sets the CA's controls, so you do not write a permission policy to get them. At launch the one affiliation is `IAM_WORKLOAD_IDENTITY` (AWS IAM for agents and workloads, which is in preview).

This demo creates a general-purpose CA and a service-affiliated CA, compares them, associates a resource, and then probes what the Emulator enforces and what it accepts. It ends with a plain statement of both lists.

<p align="center"><a href="video/r093-private-ca-service-affiliated.mp4"><img src="video/r093-private-ca-service-affiliated-poster.jpg" alt="Play the R093 video: AWS Private CA service-affiliated mode (64 s, no sound)" width="480"></a></p>

**Video:** [r093-private-ca-service-affiliated.mp4](video/r093-private-ca-service-affiliated.mp4), 64 seconds, no sound. GitHub offers it as a download; open it in any video player. Scenes and sources: [video/README.md](video/README.md).

> **Quick start**
>
> * **Shows:** AWS Private CA `SERVICE_AFFILIATED` mode: a general-purpose CA and a service-affiliated CA side by side, a resource association, and a list of what the Emulator enforces and accepts.
> * **Needs:** Docker running, AWS CLI v2 2.43 or later, `openssl`; live AWS also needs a signed-in AWS session.
> * **Run:** `./run.sh` (Emulator, the default; same as `./run.sh --emulator`; about 15 seconds once the Emulator is up). Live AWS: `./run.sh --real-aws` (not run yet, billed, asks you to type a confirmation); Region defaults to us-east-1; override with `region:` in `config.yaml` (no `--region` flag).
> * **PASS looks like:** `ENFORCED  one resource, one CA` in the summary, then `teardown complete`; `./verify.sh` ends with `PASS verify passed`.
> * **Teardown:** `./teardown.sh` removes what this demo created in the Emulator (`./teardown.sh --real-aws` for live AWS); `./teardown.sh --check` lists what is left and deletes nothing.
> * **More:** [Modes](#modes), [Run it in 5 minutes](#run-it-in-5-minutes-emulator), [What the Emulator enforces](#what-the-emulator-enforces-and-what-it-accepts), [Real AWS mode](#real-aws-mode-not-run), [Cost](#cost)

## Modes

| Mode | Command | Cost | Status |
|---|---|---|---|
| Emulator (default) | `./run.sh` | $0 | Run end to end, output below |
| Real AWS | `./run.sh --real-aws` (or `./real-aws.sh`) | About $0.03 per hour for one service-affiliated CA | **Not run.** Creating a Private CA on real AWS was out of bounds when this was built. Written to the documented API; treat as unverified |

## Run it in 5 minutes (Emulator)

Prerequisites: Docker running, AWS CLI v2 (2.43 or later has the service-affiliated commands), `openssl`.

```bash
git clone https://github.com/aws-samples/sample-reinvent-recap-2026.git
cd sample-reinvent-recap-2026/R093-private-ca-service-affiliated
cp config.example.yaml config.yaml     # optional: every key has a default
./run.sh                               # starts the Emulator, runs the demo, deletes the CAs, stops the Emulator
./verify.sh                            # runs it again and asserts the output
./teardown.sh                          # idempotent; run it if a run was interrupted
./teardown.sh --check                  # read-only: lists what exists (Emulator, real AWS)
./teardown.sh --all --yes              # removes everything: real AWS CAs, Emulator CAs, the Emulator
```

`./run.sh --keep` leaves the Emulator running afterwards. If an Emulator is already healthy on `emulator_port`, `run.sh` reuses it and does not stop it.

## What the Emulator enforces and what it accepts

Probed against Emulator v1.0.1111 (acm-pca scores 144/146 in the published fidelity tests, none of which cover the service-affiliated operations). All of this is from the run below.

| Behavior | Emulator | Real AWS (per the user guide) |
|---|---|---|
| `SERVICE_AFFILIATED` without `ServiceAffiliation` | Refused (`ValidationException`) | Required: "you must also specify ServiceAffiliation" |
| `ServiceAffiliation` on a general-purpose CA | Refused (`InvalidArgsException`) | Only valid with `SERVICE_AFFILIATED` |
| `DescribeCertificateAuthority` shows `UsageMode` and `ServiceAffiliation` | Yes. `ServiceAffiliation` is absent for general-purpose | Same ("present only when the CA is service-affiliated") |
| Association on a general-purpose CA | Refused (`InvalidStateException`) | Same idea |
| Same resource associated with a second CA | Refused (`ConflictException`) | Not documented |
| Association create, list, delete, and CA in `DELETED` state | Work; association calls on a deleted CA are refused | Idempotent calls per the CLI help |
| Unknown `ServiceAffiliationCode` (`NOT_A_SERVICE`) | **Accepted** | Only `IAM_WORKLOAD_IDENTITY` is listed |
| End-entity `IssueCertificate` from a service-affiliated CA as the plain caller | **Accepted** (certificate issued) | Only the CA's own root certificate can be issued; end-entity and subordinate certificates are refused |
| `DeleteCertificateAuthority` while associated | **Accepted** (CA goes to `DELETED`; it can be restored) | Console always blocks it; the API blocks it depending on the affiliation |

So the Emulator is good for the data model and the association workflow. The two behaviors that make the mode a control (only the affiliated service issues, and the CA cannot be deleted while in use) are accepted without a check, so the demo prints them as such and does not present them as enforced. Showing them enforced needs a real service-affiliated CA.

## Real output (Emulator)

Trimmed from `./run.sh`; ARNs shortened.

```text
--- 1. Create a general-purpose CA and a service-affiliated CA (affiliation: IAM_WORKLOAD_IDENTITY)
general-purpose:     arn:aws:acm-pca:us-east-1:000000000000:certificate-authority/724eaf75-...
service-affiliated:  arn:aws:acm-pca:us-east-1:000000000000:certificate-authority/7f1dc6d4-...

--- 2. DescribeCertificateAuthority side by side

Field                  | General-purpose CA         | Service-affiliated CA
-----------------------+----------------------------+---------------------------
Status                 | ACTIVE                     | ACTIVE
UsageMode              | GENERAL_PURPOSE            | SERVICE_AFFILIATED
ServiceAffiliation     | -                          | IAM_WORKLOAD_IDENTITY

--- 3. Does the API check the affiliation fields?
SERVICE_AFFILIATED without --service-affiliation:
  An error occurred (ValidationException) when calling the CreateCertificateAuthority operation: 1 validation error detected: Value null or empty at 'serviceAffiliation' failed to satisfy constraint: Member must not be null or empty.
ServiceAffiliation on a general-purpose CA:
  An error occurred (InvalidArgsException) when calling the CreateCertificateAuthority operation: ServiceAffiliation can be specified only when UsageMode is SERVICE_AFFILIATED.
Unknown code NOT_A_SERVICE: accepted (arn:aws:acm-pca:...)

--- 4. Associate a resource, then list the associations
Associate with the general-purpose CA:
  An error occurred (InvalidStateException) when calling the CreateCertificateAuthorityAssociation operation: The certificate authority is not service-affiliated, so no Amazon Web Services resource can be associated with it.
Associate with the service-affiliated CA: OK
{ "Associations": [ { "CertificateAuthorityArn": "...", "AssociatedResourceArn": "arn:aws:iam::111122223333:workload-identity-provider/r093-pca-placeholder", "CreatedAt": "..." } ],
  "ServiceAffiliation": { "ServiceAffiliationCode": "IAM_WORKLOAD_IDENTITY" } }
Same resource, second CA:
  An error occurred (ConflictException) when calling the CreateCertificateAuthorityAssociation operation: The Amazon Web Services resource is already associated with another certificate authority.

--- 5. Issue an end-entity certificate directly, as the plain caller
general-purpose CA: ISSUED  .../certificate/5c9ecf69...
service-affiliated CA: ISSUED  .../certificate/39d3bde3...

--- 6. Delete the service-affiliated CA while it is associated
CA disabled (a CA must be DISABLED before it can be deleted).
ACCEPTED: status is now DELETED, although an association exists.
NOTE Gap: the Emulator does not block deletion while associated. ... Restoring the CA to continue.
Restored: status DISABLED

--- 7. Remove the association, then delete the CA
Associations left: 0
Service-affiliated CA status: DELETED  (restorable until 2026-12-14T23:19:57+00:00)

--- Summary: what the Emulator enforces and what it accepts
ENFORCED  SERVICE_AFFILIATED needs a ServiceAffiliation
ENFORCED  ServiceAffiliation only with SERVICE_AFFILIATED
ACCEPTED  any ServiceAffiliationCode (real AWS lists only IAM_WORKLOAD_IDENTITY)
ENFORCED  associations only on a service-affiliated CA
ENFORCED  one resource, one CA
ACCEPTED  caller can issue an end-entity cert from a service-affiliated CA (docs: only the affiliated service can)
ACCEPTED  delete CA while associated (docs: blocked, always in the console)
==> Teardown: deleting every CA named r093-pca-*
==> Deleted 3 CA(s) with the prefix 'r093-pca'.

teardown complete
```

The whole run takes about 15 seconds after the Emulator is up.

## Real AWS mode (not run)

`./real-aws.sh` follows the documented API: create a `SERVICE_AFFILIATED` root CA with `ServiceAffiliationCode=IAM_WORKLOAD_IDENTITY`, self-sign it to activate it, describe it, try an end-entity `IssueCertificate` as the caller, and, only with `--try-association`, try `CreateCertificateAuthorityAssociation` with a placeholder ARN and, if that succeeds, try deleting while associated. The association step is off by default because IAM manages associations for this affiliation and the placeholder ARN is not a resource in your account. It prints a cost banner and needs you to type `create real CAs` (or pass `--yes`). A trap deletes the CA at the end. `--with-general` adds a general-purpose CA for the side-by-side table; that one costs about $0.55 per hour, so the script stays short.

What the script cannot know until someone runs it:

* Whether the account can create an `IAM_WORKLOAD_IDENTITY` CA. AWS IAM for agents is in preview, so access may need to be requested. The script stops with that message if the create call is refused.
* Whether a caller may call `CreateCertificateAuthorityAssociation` directly. The user guide says IAM creates the association when you attach the CA as the provider's X.509 outbound signer, and that you do not call AWS Private CA for it. With `--try-association` the script tries and reports the answer. For a real association, follow the IAM for agents guide to create a workload identity provider.
* The ARN format of a workload identity provider. `associated_resource_arn` is a placeholder.
* The key algorithms the affiliation allows. `key_algorithm` defaults to `RSA_2048`.
* The Region. The CA for AWS IAM for agents is created in `us-east-1`, the primary Region; the script warns when `region` is something else.

## Cost

* Emulator: $0.
* Real AWS (if you run it): $20 per service-affiliated CA per month, pro-rated, about $0.03 per hour, plus $0.001233 per certificate validity-hour. A general-purpose CA is $400 per month, about $0.55 per hour. A CA is billed until you delete it; a deleted CA is restorable for 7 to 30 days (`deletion_days`, default 7) and you pay for the deleted time if you restore it. Source: https://aws.amazon.com/private-ca/pricing/

## Permissions (real AWS)

Least privilege for `real-aws.sh` and `teardown.sh --real-aws`, scoped to `arn:aws:acm-pca:<region>:<account>:certificate-authority/*` where the action takes a resource:

`acm-pca:CreateCertificateAuthority`, `acm-pca:TagCertificateAuthority`, `acm-pca:ListTags`, `acm-pca:DescribeCertificateAuthority`, `acm-pca:ListCertificateAuthorities` (resource `*`), `acm-pca:GetCertificateAuthorityCsr`, `acm-pca:IssueCertificate`, `acm-pca:GetCertificate`, `acm-pca:ImportCertificateAuthorityCertificate`, `acm-pca:UpdateCertificateAuthority`, `acm-pca:DeleteCertificateAuthority`, `acm-pca:CreateCertificateAuthorityAssociation`, `acm-pca:ListCertificateAuthorityAssociations`, `acm-pca:DeleteCertificateAuthorityAssociation`, plus `sts:GetCallerIdentity`.

`acm-pca:ListTags` is what lets teardown prove a CA is the demo's own before deleting it. The action names match the Service Authorization Reference for AWS Private CA (read 2026-12-09). The Emulator does not evaluate IAM.

## Things to know

* AWS IAM for agents is in preview, and it is the only service that can use a service-affiliated CA at launch. Preview features can change, so plan for that before relying on it in production.
* The service sets the CA's validity, revocation, key algorithm and deletion-protection settings. Each affiliation's topic in the user guide lists its values.
* On a service-affiliated CA, `IssueCertificate` only issues the CA's own root certificate, `UpdateCertificateAuthority` changes only the status, and `PutPolicy` and audit reports are not available.
* The documented teardown order for `IAM_WORKLOAD_IDENTITY`: detach the CA in IAM (delete the signer), confirm `ListCertificateAuthorityAssociations` is empty, disable the CA, then delete it.
* This demo's teardown removes associations itself through AWS Private CA, which is fine for the CAs it creates. It is not the teardown path for a CA you attached in IAM: detach that one in IAM first, as above.
* Config values are allowlisted: `region` must look like `us-east-1`, `key_algorithm` is one of the six listed in `config.example.yaml`, `deletion_days` is 7 to 30, and `service_affiliation_code` is uppercase letters, digits and underscores.
* Teardown deletes only CAs this demo created. In real AWS a CA must have a common name that starts with `<name_prefix>-` and carry the tag `demo=reinvent-2026-recap`; a CA that only shares the prefix is left alone and named in a note. `name_prefix` accepts 3 to 32 lowercase letters, digits and hyphens. `./teardown.sh --all` asks for a typed `yes` (or `--yes`) before it deletes anything.
* The Emulator keeps deleted CAs in the `DELETED` state like AWS, so a list call after teardown shows them. `teardown.sh` and `verify.sh` count only CAs outside `DELETED`.

## Files

| File | Purpose |
|---|---|
| `run.sh` | Emulator demo (default); `--real-aws` hands over to `real-aws.sh` |
| `real-aws.sh` | Real AWS mode with cost banner and confirmation. Not run |
| `lib.sh` | Helpers: CA creation, activation, issue, side-by-side table, deletion |
| `teardown.sh` | Deletes every CA named `<name_prefix>-*`, stops the Emulator. `--real-aws` for the real account |
| `verify.sh` | Runs `run.sh` and asserts the output |
| `config.example.yaml` | All keys, defaults shown |
| `tests/run-tests.sh` | Offline checks |
| `demo-script.md` | Presenter guide |

## Tests

```bash
tests/run-tests.sh      # offline: bash -n, config parsing, JSON shapes, CLI flag names, real-AWS safety checks
```

It ends with `All checks passed.`

## License

This sample is licensed under the MIT-0 License. See the [LICENSE](LICENSE) file.
