# R044 video: what did this agent session cost?

`r044-agentcore-cost-visibility.mp4` is a 65-second, 16:9 (1920x1080, 30 fps) silent video for customer presentations. It opens with the re:Invent wordmark turning into re:Cap, then shows, in order:

1. Title card: "Agent cost visibility", marked IN PREVIEW.
2. Why it matters: the Bedrock bill shows one token total and does not say which agent, conversation or step spent it.
3. How it works, one idea per scene: every step (span) gets an estimated cost from public list prices; you drill from the total to an agent, a session, a trace and the single call; cost metrics in CloudWatch let you set an alarm.
4. Result from this demo's live run (us-west-2, 2026-12-08): estimated cost of USD 0.0157 and 0.0140 for the research sessions and USD 0.0055 for the tool session, as listed in `../README.md`. These are estimates at list price, not an invoice.
5. Closing card: "Try it in the re:Cap samples", with a QR code to this folder on GitHub. The commands to run the demo are in `../README.md`.

Each text stays on screen at least 0.5 s plus 0.3 s per word after it has fully appeared. All reading text is 28 px or larger. Every number comes from `../README.md` and `../demo-script.md`. The video does not run the demo.

## Format

Same layout as the R106 video: black opening, dark purple-and-orange background, header with the AWS logo, a chapter label (`AMAZON BEDROCK AGENTCORE / <section>`), a segmented progress bar (one segment per scene, 7 in total) and the re:Invent mark, then a rounded panel with a framed visual on the left and text on the right. `DESIGN.md` is the AWS Official style guide plus a table of where the reference format overrides it.

| Time | Scene |
|---|---|
| 0.0 - 2.6 s | Opening: re:Invent becomes re:Cap |
| 2.6 - 6.8 s | Title (Feature) |
| 6.8 - 15.6 s | Why it matters |
| 15.6 - 26.6 s | How it works 1: every step gets a price tag |
| 26.6 - 37.6 s | How it works 2: follow the money down |
| 37.6 - 48.6 s | How it works 3: get an alarm when cost climbs |
| 48.6 - 57.6 s | Result |
| 57.6 - 65.4 s | Try it |

## Fonts

All text is set in Amazon Ember Display (Heavy for headlines, the wordmark and the chapter label; Regular for subtitles; Light for the header mark) and Amazon Ember Mono Regular. The font files are not in this repo because their license does not allow redistribution. Put these four files from the AWS brand kit in `assets/fonts/` before rendering, or the text falls back to a generic font:

* `AmazonEmberDisplay_Lt.woff2`
* `AmazonEmberDisplay_Rg.woff2`
* `AmazonEmberDisplay_He.woff2`
* `AmazonEmberMono_Rg.woff2`

## Re-render

Node.js 22 or later:

```bash
npx --yes hyperframes@0.10.60 check
npx --yes hyperframes@0.10.60 render --fps 30 --output r044-agentcore-cost-visibility.mp4
```

Sources: `index.html` mounts one scene per file in `compositions/` (`open`, `chrome`, `title`, `hook`, `spans`, `drill`, `alarm`, `click`, `land`). `chrome` draws the background, header and progress bar for the whole video. `assets/aws-logo.svg` is the AWS logo; the QR code in `compositions/land.html` is inline SVG, generated offline.

## Sources

Read on 2026-12-22 through the AWS Knowledge MCP server of the AWS agent toolkit:

* Status (Public Preview, US West (Oregon), US East (N. Virginia), US East (Ohio)): https://aws.amazon.com/about-aws/whats-new/2026/12/agentcore-agent-fleet-cost-visibility/
* Estimates come from public list prices, are not an invoice, and cover work after setup: https://docs.aws.amazon.com/bedrock-agentcore/latest/devguide/acv-about-agent-cost-visibility.html
* Cost metrics in CloudWatch, with their own CloudWatch charges, and alarms on `EstimatedCostTotal`: https://docs.aws.amazon.com/bedrock-agentcore/latest/devguide/acv-turn-on-cost-metrics.html
* Skill checked: `aws-billing-and-cost-management` (found with the agent_skills search).
* Measured figures and demo mechanics: `../README.md` and `../demo-script.md`.
