# R048 video: a written procedure becomes a rule the gateway enforces

`r048-greenlight-agent-rules.mp4` is a 65-second, 16:9 (1920x1080, 30 fps) silent video for customer presentations. It opens with the re:Invent wordmark turning into re:Cap. It then shows how AWS Greenlight (preview) turns a shop's refund procedure ("a refund over 100 USD needs a manager's approval") into policies that an Amazon Bedrock AgentCore gateway checks on every tool call. You see the policies drafted from the procedure and the agent's recorded calls, checked with automated reasoning and approved by a person. Then three refund calls go through the gateway in a row: 50 USD allowed, 500 USD with no approval denied before the refund tool runs, and 50 USD allowed again. The result card shows what the demo is designed to show. The demo's README lists the live run under enforcement as not yet verified.

## Scenes

| Time | Scene | Section |
|---|---|---|
| 0.0 to 2.6 s | Opening: re:Invent turns into re:Cap | none |
| 2.6 to 6.8 s | Title: "AWS Greenlight", chip "IN PREVIEW" | Feature |
| 6.8 to 15.8 s | Why it matters: an agent that can issue refunds, the 100 USD rule, a 500 USD request with no manager named; the rule lives outside the agent | Why it matters |
| 15.8 to 26.3 s | Greenlight drafts policies from the procedure and the recorded calls | How it works |
| 26.3 to 37.3 s | The approved_by clarification, a check that comes back Verified, nothing changes until you approve | How it works |
| 37.3 to 48.3 s | Loop of three calls through the gateway; the decision log grows one line per call | How it works |
| 48.3 to 57.3 s | Result: 50 USD allowed, 500 USD with no approval denied, before the tool runs | Result |
| 57.3 to 65.1 s | Try it: QR code to this folder on GitHub | Try it |

Each text stays on screen for at least 0.5 s plus 0.3 s per word once it is fully visible. All reading text is 28 px or larger. Every number and name comes from `../README.md`, `../demo-script.md` and `../docs/sop.md`. The video does not run the demo. The commands to run the demo are in `../README.md`.

## Format

The layout follows the re:Invent recap reference video. It has a black opening with the wordmark and a dark purple-and-orange background. The header holds the AWS logo, a chapter label (`AWS GREENLIGHT / <section>`), a segmented progress bar (one segment per scene, 7 in total) and the re:Invent mark. Below it sits a rounded panel with a framed visual on the left and text on the right. `DESIGN.md` is the AWS Official style guide plus a table of where the reference format overrides it.

## Fonts

All text is set in Amazon Ember Display (Heavy for headlines, the wordmark and the chapter label; Regular for subtitles; Light for the header mark) and Amazon Ember Mono Regular (tags, log lines). The font files are not in this repo because their license does not allow redistribution. Before rendering, put these four files from the AWS brand kit in `assets/fonts/`. Without them the text falls back to a generic font:

* `AmazonEmberDisplay_Lt.woff2`
* `AmazonEmberDisplay_Rg.woff2`
* `AmazonEmberDisplay_He.woff2`
* `AmazonEmberMono_Rg.woff2`

## Re-render

Node.js 22 or later:

```bash
npx --yes hyperframes@0.10.60 check
npx --yes hyperframes@0.10.60 render --fps 30 --output r048-greenlight-agent-rules.mp4
```

`index.html` mounts one scene per file in `compositions/` (`open`, `chrome`, `title`, `hook`, `learn`, `review`, `enforce`, `click`, `land`). `chrome` draws the background, header and progress bar for the whole video. `assets/aws-logo.svg` is the AWS logo. The QR code in `compositions/land.html` is inline SVG, generated offline.

## Sources

Read on 2026-12-22 through the AWS Knowledge MCP server (AWS agent toolkit):

* Status "IN PREVIEW": [AWS Greenlight (Preview), What's New, 1 December 2026](https://aws.amazon.com/about-aws/whats-new/2026/12/aws-greenlight-preview/), and [What is AWS Greenlight for Agents?](https://docs.aws.amazon.com/greenlight/latest/userguide/what-is-greenlight.html) ("This service is in preview release and is subject to change").
* Mechanism (drafts from procedures and recorded calls, automated reasoning checks, nothing applied before approval, enforced by the gateway's policy engine on every call): [What is AWS Greenlight for Agents?](https://docs.aws.amazon.com/greenlight/latest/userguide/what-is-greenlight.html), [Use an AgentCore Gateway with Policy](https://docs.aws.amazon.com/bedrock-agentcore/latest/devguide/use-gateway-with-policy.html).
* Agent skill checked: `writing-agentcore-policy` (AgentCore Policy on a gateway, written only after explicit developer approval).
* No cost statement is shown in the video.
