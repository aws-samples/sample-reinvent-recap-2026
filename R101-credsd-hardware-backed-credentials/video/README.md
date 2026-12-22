# R101 video: AWS credentials sealed by your machine's hardware keystore

`r101-credsd-hardware-backed-credentials.mp4` is a 65-second, 16:9 (1920x1080, 30 fps) silent video for customer presentations. It opens with the re:Invent wordmark turning into re:Cap, then shows how AWS Credential Daemon (credsd, in preview) keeps an AWS sign-in out of plain text files: the sign-in is sealed under a key in the machine's keystore, tools get temporary sessions that a per-fetch policy can narrow, and every request is logged with the process tree that made it. It ends with the result of this demo's run and a QR code to this folder.

## Scenes

| Time | Scene | Shows |
|---|---|---|
| 0:00.0 | Opening | re:Invent turns into re:Cap |
| 0:02.6 | Feature | "AWS Credential Daemon", open source, in preview |
| 0:06.6 | Why it matters | An AWS key in a plain text file that anything running as you can read; the value: no key file to steal, and tools get only what they need |
| 0:16.1 | How it works | Sign in once; credsd seals it under a keystore key that cannot be exported (data protection keychain on macOS, Trusted Platform Module chip on Linux). On disk: settings with no secret and a sealed `sso_token.enc` |
| 0:27.1 | How it works | Every fetch returns a temporary session; with `--policy`, `DescribeRegions` is refused by AWS while `ListAllMyBuckets` still works |
| 0:38.1 | How it works | An illustrated loop of successive requests: each `creds get` returns a temporary session and adds one line to the audit log, with the process tree and the agent signal (`no_agent`, `claim_only`, `unreported_agent`, the signals named in the demo docs) |
| 0:48.6 | Result | From the demo run (credsd 0.3.0 on macOS): no key or token in the clear, and the narrowed session refused |
| 0:57.6 | Try it | "Try it in the re:Cap samples", with a QR code to this folder on GitHub. The commands to run the demo are in `../README.md` |

Each text stays on screen at least 0.5 s plus 0.3 s per word after it has fully appeared. All reading text is 28 px or larger.

Every name and result comes from `../README.md` and `../demo-script.md`. The video does not run the demo.

## Format

The layout follows the re:Invent recap reference video: black opening with the wordmark, dark purple-and-orange background, header with the AWS logo, a chapter label (`AWS CREDENTIAL DAEMON / <section>`), a segmented progress bar (one segment per scene, 7 in total) and the re:Invent mark, then a rounded panel with a framed visual on the left and text on the right. `DESIGN.md` is the AWS Official style guide.

## Fonts

All text is set in Amazon Ember Display (Heavy for headlines, the wordmark and the chapter label; Regular for subtitles; Light for the header mark) and Amazon Ember Mono Regular (tags, file names, log lines). The font files are not in this repo because their license does not allow redistribution. Put these four files from the AWS brand kit in `assets/fonts/` before rendering, or the text falls back to a generic font:

* `AmazonEmberDisplay_Lt.woff2`
* `AmazonEmberDisplay_Rg.woff2`
* `AmazonEmberDisplay_He.woff2`
* `AmazonEmberMono_Rg.woff2`

## Re-render

Node.js 22 or later:

```bash
npx --yes hyperframes@0.10.60 check
npx --yes hyperframes@0.10.60 render --fps 30 --output r101-credsd-hardware-backed-credentials.mp4
```

Sources: `index.html` mounts one scene per file in `compositions/` (`open`, `chrome`, `title`, `hook`, `seal`, `narrow`, `audit`, `click`, `land`). `chrome` draws the background, header and progress bar for the whole video. `assets/aws-logo.svg` is the AWS logo; the QR code in `compositions/land.html` is inline SVG, generated offline.

## Sources

Read on 2026-12-22:

* [AWS announces preview of AWS Credential Daemon for on-host credentials management](https://aws.amazon.com/about-aws/whats-new/2026/12/aws-credential-daemon/) (What's New): preview status, open source under Apache 2.0, macOS and Linux, inline scope-down policies, local audit log.
* [Introducing AWS Credential Daemon](https://aws.amazon.com/blogs/security/introducing-aws-credential-daemon/) (AWS Security Blog): sealing under a key held by the machine's secure hardware or keychain, sessions vended on demand, the caller recorded in a local audit log.
* [Sealing credentials with AWS Credential Daemon](https://docs.aws.amazon.com/cli/latest/userguide/cli-authentication-credsd.html) (AWS CLI User Guide): developer preview, process tree of each caller in the local audit log.
* [Using AWS Credential Daemon with the AWS CLI and AWS SDKs](https://docs.aws.amazon.com/cli/latest/userguide/getting-started-credsd-credential-process.html) (AWS CLI User Guide): `credential_process` profile, removing or replacing a credential needs approval.
