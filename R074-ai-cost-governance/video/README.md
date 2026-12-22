# R074 video: AI spend you can see and budget the same day

`r074-ai-cost-governance.mp4` is a 66-second, 16:9 (1920x1080, 30 fps) silent video for customer presentations. It opens with the re:Invent wordmark turning into re:Cap, then shows, in order:

1. Title card (2.6 s): "AI cost governance" in AWS Billing and Cost Management, chip "DAILY AI BUDGETS".
2. Why it matters (6.8 s): the AI bill used to show up next month; now you see the spend the same day and get alerted within minutes.
3. How it works, one idea per scene (16.2 s, 27.2 s and 38.2 s): set a daily AI budget with alerts at 50% and 100%; Bedrock requests are counted in the budget within minutes; the alert travels from AWS Budgets through an Amazon SNS topic to an Amazon SQS queue.
4. Result (49.2 s): from this demo's real run (7 December 2026, us-east-1), 20 requests succeeded and the 100% alert reached the queue about 8 minutes later, on a USD 0.19 budget.
5. Closing card (58.2 s): "Try it in the re:Cap samples", with a QR code to this folder on GitHub. The commands to run the demo are in `../README.md`.

The opening runs 0 to 2.6 s and the title card starts right after it. Each text stays on screen at least 0.5 s plus 0.3 s per word after it has fully appeared. All reading text is 28 px or larger. Every number comes from `../README.md` and `../demo-script.md`. The video does not run the demo.

## Format

16:9, 1920x1080, 30 fps, silent. Black opening, dark purple-and-orange background, header with the AWS logo, a chapter label (`AWS BILLING AND COST MANAGEMENT / <section>`), a segmented progress bar (7 segments) and the re:Invent mark, then a rounded panel with a framed visual on the left and text on the right. `DESIGN.md` is the AWS Official style guide plus a table of where the reference format overrides it.

## Fonts

All text is set in Amazon Ember Display and Amazon Ember Mono Regular. The font files are not in this repo because their license does not allow redistribution. Put these four files from the AWS brand kit in `assets/fonts/` before rendering, or the text falls back to a generic font:

* `AmazonEmberDisplay_Lt.woff2`
* `AmazonEmberDisplay_Rg.woff2`
* `AmazonEmberDisplay_He.woff2`
* `AmazonEmberMono_Rg.woff2`

## Re-render

Node.js 22 or later:

```bash
npx --yes hyperframes@0.10.60 check
npx --yes hyperframes@0.10.60 render --fps 30 --output r074-ai-cost-governance.mp4
```

Sources: `index.html` mounts one scene per file in `compositions/` (`open`, `chrome`, `title`, `hook`, `budget`, `burst`, `alert`, `click`, `land`). `chrome` draws the background, header and progress bar for the whole video. `assets/aws-logo.svg` is the AWS logo; the QR code in `compositions/land.html` is inline SVG, generated offline.

## Sources

Read 2026-12-22 through the AWS Knowledge MCP server of the AWS agent toolkit, and checked against the `aws-billing-and-cost-management` skill (budgets reference).

* [AWS announces AI cost governance in AWS Billing and Cost Management](https://aws.amazon.com/about-aws/whats-new/2026/12/ai-cost-governance/) (1 Dec 2026): the AI cost dashboard and AI budgets are available at no additional cost; user and group budgets are in preview.
* [Announcing AI cost governance in AWS Billing and Cost Management](https://aws.amazon.com/blogs/aws-cloud-financial-management/ai-cost-governance/): alerts within minutes of usage.
* [Blocking Amazon Bedrock usage with an AI cost budget](https://docs.aws.amazon.com/cost-management/latest/userguide/budgets-action-block-bedrock.html)
* Demo numbers: `../README.md` and `../demo-script.md`.
