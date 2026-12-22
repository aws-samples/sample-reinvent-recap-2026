# R041 video: switch the model for one call, keep the conversation

`r041-agentcore-harness-ergo.mp4` is a 66-second, 16:9 (1920x1080, 30 fps) silent video for customer presentations. It opens with the re:Invent wordmark turning into re:Cap. Then it shows how an Amazon Bedrock AgentCore harness runs Amazon Ergo as its default model, how one `InvokeHarness` call names a different Ergo model for that turn only, and how the next turn, back on the default, still recalls the secret word MANGO. The video shows what the demo is designed to show. It does not show a recorded run, and it does not run the demo.

## Scenes

| Time | Section | Scene |
|---|---|---|
| 0.0 to 2.6 s | Opening | re:Invent turns into re:Cap |
| 2.6 to 7.2 s | Feature | Title card: "Amazon Ergo in the AgentCore harness", chip "Per-call model override" |
| 7.2 to 16.2 s | Why it matters | One step of a live conversation needs a different model. Switch for one call and keep the conversation, with no redeploy |
| 16.2 to 26.7 s | How it works | A harness is an agent loop you configure (`CreateHarness`): model `us.amazon.ergo-1.0`, prompt, no tools, memory disabled, 4 iterations |
| 26.7 to 37.7 s | How it works | One call can override the model: turn 2 uses `global.amazon.ergo-1.0`, the harness default stays the same |
| 37.7 to 48.7 s | How it works | The session keeps the context: all three turns share one `runtimeSessionId`, turn 3 recalls MANGO |
| 48.7 to 58.2 s | Result | What the demo is designed to show: 3 turns, 2 Ergo model profiles, 1 session. No additional charge for the harness itself; you pay for runtime and model tokens |
| 58.2 to 66.0 s | Try it | "Try it in the re:Cap samples", this folder, the AWS logo, a QR code to this folder on GitHub |

Each text stays on screen at least 0.5 s plus 0.3 s per word after it has fully appeared. All reading text is 28 px or larger. Every name and model ID comes from `../README.md` and `../demo-script.md`. The commands to run the demo are in `../README.md`.

## Format

Same layout as the other re:Cap demo videos: black opening with the wordmark, dark purple-and-orange background, header with the AWS logo, a chapter label (`AMAZON BEDROCK AGENTCORE / <section>`), a segmented progress bar (one segment per scene, 7 in total) and the re:Invent mark, then a rounded panel with a framed visual on the left and text on the right. `DESIGN.md` is the AWS Official style guide plus a table of where the reference format overrides it.

## Fonts

All text is set in Amazon Ember Display (Heavy for headlines, the wordmark and the chapter label; Regular for subtitles; Light for the header mark) and Amazon Ember Mono Regular (tags, model IDs). The font files are not in this repo because their license does not allow redistribution. Put these four files from the AWS brand kit in `assets/fonts/` before rendering, or the text falls back to a generic font:

* `AmazonEmberDisplay_Lt.woff2`
* `AmazonEmberDisplay_Rg.woff2`
* `AmazonEmberDisplay_He.woff2`
* `AmazonEmberMono_Rg.woff2`

## Re-render

Node.js 22 or later:

```bash
npx --yes hyperframes@0.10.60 check
npx --yes hyperframes@0.10.60 render --fps 30 --output r041-agentcore-harness-ergo.mp4
```

Sources: `index.html` mounts one scene per file in `compositions/` (`open`, `chrome`, `title`, `hook`, `harness`, `override`, `context`, `click`, `land`). `chrome` draws the background, header and progress bar for the whole video. `assets/aws-logo.svg` is the AWS logo; the QR code in `compositions/land.html` is inline SVG, generated offline.

## Sources

Read on 2026-12-22 through the AWS Knowledge MCP server of the AWS agent toolkit:

* Status ("Available now"): [AgentCore harness is now generally available](https://aws.amazon.com/about-aws/whats-new/2026/06/amazon-bedrock-agentcore-harness-generally-available/) and [Amazon Bedrock AgentCore harness now supports Amazon Ergo](https://aws.amazon.com/about-aws/whats-new/2026/12/agentcore-harness-amazon-ergo/) (posted 2026-12-01, no preview label).
* Per-call model override and unchanged defaults: [InvokeHarness API reference](https://docs.aws.amazon.com/bedrock-agentcore/latest/APIReference/API_InvokeHarness.html) and [Models and instructions](https://docs.aws.amazon.com/bedrock-agentcore/latest/devguide/harness-models.html).
* Cost ("no additional charge for the harness itself"; Runtime, model tokens and other used capabilities are billed): [Observability and cost controls](https://docs.aws.amazon.com/bedrock-agentcore/latest/devguide/harness-operations.html).
* Skills checked: `amazon-bedrock` (`references/agentcore-harness.md`, "Per-Invocation Overrides") and `aws-billing-and-cost-management` (`references/pricing-lookup.md`). The video quotes no rates.
