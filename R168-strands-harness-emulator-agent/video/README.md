# R168 video: an assembled agent that builds AWS resources on AWS Emulator

`r168-strands-harness-emulator-agent.mp4` is a 66-second, 16:9 (1920x1080, 30 fps) silent video for customer presentations. It opens with the re:Invent wordmark turning into re:Cap, then shows how a Strands harness agent gets a full set of tools from one call, runs its shell in a locked-down Docker container, and sends every AWS command to AWS Emulator on your machine, so nothing touches your AWS account. The model is the only part that uses your account. Every number comes from `../README.md` and `../demo-script.md`; the video does not run the demo.

## Scenes

| Time | Section | What it shows |
|---|---|---|
| 0.0 to 2.6 s | Opening | re:Invent turns into re:Cap |
| 2.6 to 7.6 s | Feature | "Strands harness": a full agent in one call, building on a local AWS (chip: OPEN SOURCE) |
| 7.6 to 16.6 s | Why it matters | An agent with a shell and your AWS sign-in sends every command to your real account; point it at a disposable AWS instead |
| 16.6 to 27.1 s | How it works | `create_harness()` returns an agent with a shell, file tools, memory and a tuned system prompt; the model runs on Amazon Bedrock |
| 27.1 to 37.6 s | How it works | The shell runs in a Docker container that sees only `out/work/`: no `~/.aws`, no home folder, no Docker socket, no root |
| 37.6 to 49.1 s | How it works | The agent's AWS CLI calls go to AWS Emulator; a loop (marked ILLUSTRATION) shows three runs, each building the bucket, the table with 5 orders and the queue with 5 messages from scratch |
| 49.1 to 58.1 s | Result | What a good run shows: 8 of 8 independent `verify.sh` checks pass, 0 resources in your AWS account; cost is Amazon Bedrock tokens for the model calls, and the Emulator has no service fee |
| 58.1 to 65.9 s | Try it | "Try it in the re:Cap samples", the repo and this folder, and a QR code to this folder on GitHub |

Each text stays on screen at least 0.5 s plus 0.3 s per word after it has fully appeared. All reading text is 28 px or larger.

## Format

Strands Agents style (`DESIGN.md`, with a table of where the re:Cap format overrides it): dark `#0E0E0E` surface, green `#00CC5F` accent, blurred diagonal wave strips, glass panels. Header with the AWS logo, a chapter label (`STRANDS AGENTS / <section>`), a segmented progress bar (one segment per scene, 7 in total) and the re:Invent mark.

## Fonts

The font files are not in this repo. Put these files in `assets/fonts/` before rendering, or the text falls back to a generic font:

* From the AWS brand kit (opening wordmark and header mark): `AmazonEmberDisplay_Lt.woff2`, `AmazonEmberDisplay_Rg.woff2`, `AmazonEmberDisplay_He.woff2`, `AmazonEmberMono_Rg.woff2`
* Figtree (all other text, SIL Open Font License): `Figtree-Latin.woff2`, `Figtree-LatinExt.woff2`

Code and labels use JetBrains Mono, which HyperFrames bundles.

## Re-render

Node.js 22 or later:

```bash
npx --yes hyperframes@0.10.60 check
npx --yes hyperframes@0.10.60 render --fps 30 --output r168-strands-harness-emulator-agent.mp4
```

`index.html` mounts one scene per file in `compositions/` (`open`, `chrome`, `title`, `hook`, `harness`, `box`, `emu`, `click`, `land`). `chrome` draws the background, header and progress bar for the whole video. `assets/aws-logo.svg` is the AWS logo, `assets/curve-primary.svg` and `assets/curve-secondary.svg` are the Strands wave strips, and the QR code in `compositions/land.html` is inline SVG, generated offline.

## Sources

Read on 2026-12-22:

* [Strands harness user guide](https://strandsagents.com/docs/user-guide/harness/): one-call `create_harness()`, built-in shell and file tools, Amazon Bedrock as the default model provider, open source.
* [AWS Emulator is now available for building and testing AWS applications locally](https://aws.amazon.com/about-aws/whats-new/2026/11/aws-emulator-now-available/) (What's New): resources kept in memory, no additional service fee, no AWS account needed. Checked against the `aws-emulator` skill of the AWS agent toolkit.
* [How to estimate Amazon Bedrock costs](https://aws.amazon.com/blogs/publicsector/how-to-estimate-amazon-bedrock-costs-for-public-sector-applications/): model inference billed per input and output token. Checked against the `estimating-aws-workload-costs` skill (Bedrock token lines).
* Status: the toolkit did not confirm a general-availability or preview label for Strands harness. The closing card says "In preview" from `../README.md`, which lists the Python package as Beta and the Rust crate as a developer preview.
