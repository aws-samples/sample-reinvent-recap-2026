# R079 video: one investigation, three team Agent Spaces

`r079-ops-agent-constellations.mp4` is a 64-second, 16:9 (1920x1080, 30 fps) silent video for customer presentations. It opens with the re:Invent wordmark turning into re:Cap, then shows, in order:

1. Title card: "Constellations", new in AWS Ops Agent, for cross-team incidents.
2. Why it matters, in plain business terms: checkout is failing and the cause sits with another team; one investigation brings every owning team's findings together. An animated loop of three successive handoffs, labeled "Illustration" and without figures, shows context shrinking at each handoff (the What's New post names repeated escalations and lost context at handoffs).
3. How it works, one idea per scene: each team keeps its own Agent Space and a lead space is connected to each member from both sides; the lead engages the owning teams, and the agent decides which; the members' findings come back to the lead.
4. Result, worded as what the demo is built to show, because the live run has not been tested yet (see `../README.md`, Status): 1 investigation started in the lead space, 2 linked investigations in the team spaces. The cost tags give the Ops Agent rate per agent-second and say that idle time is not charged.
5. Closing card: "Try it in the re:Cap samples", with a QR code to this folder on GitHub. The commands to run the demo are in `../README.md`.

| Time | Scene | Section |
|---|---|---|
| 0.0 s | Opening: re:Invent turns into re:Cap | none |
| 2.6 s | Title card | Feature |
| 6.6 s | Checkout failing, cause with another team | Why it matters |
| 15.6 s | Each team keeps its own Agent Space | How it works |
| 26.1 s | The lead engages the owning teams | How it works |
| 37.1 s | Findings come back to the lead | How it works |
| 47.6 s | Result | Result |
| 56.6 s | Try it, QR code | Try it |

Each text stays on screen at least 0.5 s plus 0.3 s per word after it has fully appeared, so the scenes are paced for reading. All reading text is 28 px or larger. The video does not run the demo, and every name and number comes from `../README.md`, `../demo-script.md` and the sources below.

## Format

The layout follows the re:Invent recap reference video: black opening with the wordmark, dark purple-and-orange background, header with the AWS logo, a chapter label (`AWS OPS AGENT / <section>`), a segmented progress bar (one segment per scene, 7 in total) and the re:Invent mark, then a rounded panel with a framed visual on the left and text on the right. It leaves out the speaker badge, the bottom caption bar and the voice label. `DESIGN.md` is the AWS Official style guide plus a table of where the reference format overrides it.

## Fonts

All text is set in Amazon Ember Display (Heavy for headlines, the wordmark and the chapter label; Regular for subtitles; Light for the header mark) and Amazon Ember Mono Regular (tags, chips). The font files are not in this repo because their license does not allow redistribution. Put these four files from the AWS brand kit in `assets/fonts/` before rendering, or the text falls back to a generic font:

* `AmazonEmberDisplay_Lt.woff2`
* `AmazonEmberDisplay_Rg.woff2`
* `AmazonEmberDisplay_He.woff2`
* `AmazonEmberMono_Rg.woff2`

## Re-render

Node.js 22 or later:

```bash
npx --yes hyperframes@0.10.60 check
npx --yes hyperframes@0.10.60 render --fps 30 --output r079-ops-agent-constellations.mp4
```

Sources: `index.html` mounts one scene per file in `compositions/` (`open`, `chrome`, `title`, `hook`, `link`, `eng`, `back`, `click`, `land`). `chrome` draws the background, header and progress bar for the whole video. `assets/aws-logo.svg` is the AWS logo; the QR code in `compositions/land.html` is inline SVG, generated offline.

## Sources

Read on 2026-12-22 through the AWS Knowledge MCP server of the AWS agent toolkit.

* Status (available now): [AWS Ops Agent adds constellations for cross-team incident response](https://aws.amazon.com/about-aws/whats-new/2026/12/aws-ops-agent-constellations/), posted Dec 2, 2026. The post says AWS Ops Agent "now supports constellations" and does not call the feature a preview.
* Mechanism (lead engages members, the agent decides, summaries return, a connection exists only after both sides create it): [Agent Space Constellations](https://docs.aws.amazon.com/devopsagent/latest/userguide/configuring-integrations-and-knowledge-agent-space-constellations-index.html).
* Cost (USD 0.0083 per agent-second, billed per second of agent time, no charge while idle): [AWS Ops Agent pricing](https://aws.amazon.com/ops-agent/pricing/) (per-second billing, no charge when idle) and [AWS DevOps Agent pricing](https://aws.amazon.com/devops-agent/pricing/) (the USD 0.0083 per agent-second rate table).
* Skill checked: `aws-billing-and-cost-management` (agent toolkit skill, pricing lookup guidance). The toolkit has no skill specific to AWS Ops Agent pricing, so the numbers rest on the two pricing pages above.
