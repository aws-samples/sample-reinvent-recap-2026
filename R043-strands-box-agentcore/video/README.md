# R043 video: your agent reaches only what you allow

`r043-strands-box-agentcore.mp4` is a 66-second, 16:9 (1920x1080, 30 fps) silent video for customer presentations. It shows how Strands Box on Amazon Bedrock AgentCore Runtime checks every request an agent makes against a policy and denies anything the policy doesn't allow. It starts from a problem anyone can picture: an agent reads a customer email with a hidden line telling it to send data to another host. Then it walks through the policy check, shown as a loop of three requests that are each checked again, the two rounds of this demo's local run (refused, then allowed after the policy permits the host), and how the same Box profile entry becomes a gateway target on deploy, with every decision in Amazon CloudWatch Logs. It ends with this demo's measured result and a QR code to this folder.

## Scenes

| Time | Scene | Chapter label |
|---|---|---|
| 0:00.0 to 0:02.6 | Opening: the re:Invent wordmark turns into re:Cap | none |
| 0:02.6 to 0:06.8 | Title: "Strands Box on AgentCore", "Your agent reaches only what you allow", chip "IN PREVIEW" | Feature |
| 0:06.8 to 0:16.0 | Why it matters: a customer email with a hidden instruction, then deny by default | Why it matters |
| 0:16.0 to 0:27.0 | How it works 1: a loop of three requests (example.com, api.github.com, example.com again), each checked against the Dogwood policy every time; the decision log grows by one per request (marked ILLUSTRATION, no figures) | How it works |
| 0:27.0 to 0:38.0 | How it works 2: round 1 refused (403 Forbidden), round 2 allowed after permits for example.com | How it works |
| 0:38.0 to 0:49.0 | How it works 3: the `[egress.github]` profile entry becomes the gateway target `egress-github`; the deny record in CloudWatch Logs | How it works |
| 0:49.0 to 0:58.0 | Result: 403 to 200 for the same request, from the local run of 8 December 2026 | Result |
| 0:58.0 to 1:05.8 | Try it: "IN PREVIEW", the repo, this folder, QR code | Try it |

Each text stays on screen at least 0.5 s plus 0.3 s per word after it has fully appeared. All reading text is 28 px or larger. Every name, host, rule and result comes from `../README.md` and `../demo-script.md`. The video does not run the demo; the commands to run it are in `../README.md`.

## Format

The layout follows the re:Invent recap reference video and the R106 video: black opening with the wordmark, dark purple-and-orange background, header with the AWS logo, a chapter label (`AMAZON BEDROCK AGENTCORE / <section>`), a segmented progress bar (one segment per scene, 7 in total) and the re:Invent mark, then a rounded panel with a framed visual on the left and text on the right. `DESIGN.md` is the AWS Official style guide plus a table of where the reference format overrides it.

## Fonts

All text is set in Amazon Ember Display (Heavy for headlines, the wordmark and the chapter label; Regular for subtitles; Light for the header mark) and Amazon Ember Mono Regular (tags, policy and log lines). The font files are not in this repo because their license does not allow redistribution. Put these four files from the AWS brand kit in `assets/fonts/` before rendering, or the text falls back to a generic font:

* `AmazonEmberDisplay_Lt.woff2`
* `AmazonEmberDisplay_Rg.woff2`
* `AmazonEmberDisplay_He.woff2`
* `AmazonEmberMono_Rg.woff2`

## Re-render

Node.js 22 or later:

```bash
npx --yes hyperframes@0.10.60 check
npx --yes hyperframes@0.10.60 render --fps 30 --output r043-strands-box-agentcore.mp4
```

Sources: `index.html` mounts one scene per file in `compositions/` (`open`, `chrome`, `title`, `hook`, `policy`, `rounds`, `ship`, `result`, `land`). `chrome` draws the background, header and progress bar for the whole video. `assets/aws-logo.svg` is the AWS logo; the QR code in `compositions/land.html` is inline SVG, generated offline.

## Sources

Read on 2026-12-22 through the AWS Knowledge MCP server of the AWS agent toolkit.

* Status "IN PREVIEW": [Get started with Strands Box on AgentCore Runtime](https://docs.aws.amazon.com/bedrock-agentcore/latest/devguide/runtime-get-started-box.html) ("Strands Box is in preview") and [Release notes for Amazon Bedrock AgentCore](https://docs.aws.amazon.com/bedrock-agentcore/latest/devguide/release-notes.html) ("Run agents in Strands Box (Preview)"). Checked against the `amazon-bedrock` agent skill (`references/agentcore-runtime.md`).
* Launch and "Box: open source": [Amazon Bedrock AgentCore runtime now supports Strands Box](https://aws.amazon.com/about-aws/whats-new/2026/12/agentcore-runtime-strands-box/) (What's New, 1 December 2026).
* "Runtime: billed per second": [Amazon Bedrock AgentCore pricing](https://aws.amazon.com/bedrock/agentcore/pricing/) (Runtime microVMs: "Billing is calculated per second, using actual CPU and memory consumption"). Checked against the `aws-billing-and-cost-management` agent skill, which names this pricing page and the Price List API as the pricing source.
* Mechanism and result: `../README.md` (real output of the local run, 8 December 2026) and `../demo-script.md`.
