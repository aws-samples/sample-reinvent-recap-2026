# R045 video: an agent that runs its code in your account

`r045-claude-managed-agents.mp4` is a 66-second, 16:9 (1920x1080, 30 fps) silent video for customer presentations. It shows how Claude Managed Agents for Amazon Bedrock (preview) splits the work: Amazon Bedrock runs the agent loop and calls Claude, and every `bash` command the agent runs executes in a container in your own account, as your own IAM (Identity and Access Management) roles. The example is this demo's task: an agent reads `sales.csv` from Amazon S3, finds the top 3 products, and writes a chart and a summary back. Every number and name comes from `../README.md` and `../demo-script.md`; the video does not run the demo.

## Scenes

| Time | Scene | What it shows |
|---|---|---|
| 0.0 to 2.6 s | Opening | The re:Invent wordmark turns into re:Cap |
| 2.6 to 6.8 s | Feature | "Claude Managed Agents", long-running agents with tools in your account, IN PREVIEW |
| 6.8 to 16.0 s | Why it matters | A four-step task where each step runs code on your data; AWS runs the loop, your account runs the code |
| 16.0 to 27.0 s | How it works 1 | The plan, tool, result loop that Amazon Bedrock runs, played as three cycles: each cycle adds a tool call and its result to the session timeline of the verified run (11 s to 38 s), ending idle at 40 s after 3 tool calls |
| 27.0 to 38.0 s | How it works 2 | Each bash command runs in a per-session container on Amazon Bedrock AgentCore Runtime in your account, with the S3 bucket mounted |
| 38.0 to 49.0 s | How it works 3 | AWS CloudTrail events showing the service assuming your session role and the container working as your tool runner role |
| 49.0 to 58.0 s | Result | The verified run: 600 orders to a chart and summary in about 40 s; top 3 Aurora Laptop, Nimbus Phone, Orbit Watch; answer checked; no extra charge in preview |
| 58.0 to 65.8 s | Try it | "Try it in the re:Cap samples", the demo folder, and a QR code to this folder on GitHub |

Each text stays on screen at least 0.5 s plus 0.3 s per word after it has fully appeared. All reading text is 28 px or larger.

## Format

The layout follows the re:Invent recap reference video: black opening with the wordmark, dark purple-and-orange background, header with the AWS logo, a chapter label (`AMAZON BEDROCK / <section>`), a segmented progress bar (one segment per scene, 7 in total) and the re:Invent mark, then a rounded panel with a framed visual on the left and text on the right. It leaves out the speaker badge, the bottom caption bar and the voice label. `DESIGN.md` is the AWS Official style guide plus a table of where the reference format overrides it.

## Fonts

All text is set in Amazon Ember Display (Heavy for headlines, the wordmark and the chapter label; Regular for subtitles; Light for the header mark) and Amazon Ember Mono Regular (tags, terminal lines). The font files are not in this repo because their license does not allow redistribution. Put these four files from the AWS brand kit in `assets/fonts/` before rendering, or the text falls back to a generic font:

* `AmazonEmberDisplay_Lt.woff2`
* `AmazonEmberDisplay_Rg.woff2`
* `AmazonEmberDisplay_He.woff2`
* `AmazonEmberMono_Rg.woff2`

## Re-render

Node.js 22 or later:

```bash
npx --yes hyperframes@0.10.60 check
npx --yes hyperframes@0.10.60 render --fps 30 --output r045-claude-managed-agents.mp4
```

Sources: `index.html` mounts one scene per file in `compositions/` (`open`, `chrome`, `title`, `hook`, `loop`, `runner`, `trail`, `click`, `land`). `chrome` draws the background, header and progress bar for the whole video. `assets/aws-logo.svg` is the AWS logo; the QR code in `compositions/land.html` is inline SVG, generated offline.

## Sources

Read 2026-12-22:

* [Claude Managed Agents for Amazon Bedrock is now available in preview](https://aws.amazon.com/about-aws/whats-new/2026/12/claude-managed-agents-amazon-bedrock-preview/) (What's New): preview status, tools run in your account, no additional charge.
* [Claude Managed Agents for Amazon Bedrock (preview), user guide](https://docs.aws.amazon.com/bedrock/latest/userguide/claude-managed-agents-bedrock.html): how it works, where each part runs, and the Charges section (no additional charge during preview; Claude model use and AWS resources such as AgentCore Runtime and Amazon S3 are charged at their existing prices).
* [Introducing Claude Managed Agents for Amazon Bedrock (preview)](https://aws.amazon.com/blogs/machine-learning/introducing-claude-managed-agents-for-amazon-bedrock-preview/) (AWS Machine Learning Blog): pricing section.
* Demo results: `../README.md` (verified run in us-east-1) and `../demo-script.md`.
