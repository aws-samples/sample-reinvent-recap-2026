# R042 video: one catalog for every agent

`r042-agent-registry-fleet-view.mp4` is a 66-second, 16:9 (1920x1080, 30 fps) silent video for customer presentations. It opens with the re:Invent wordmark turning into re:Cap, then shows:

| Time | Scene | Content |
|---|---|---|
| 0.0 s | Opening | re:Invent wordmark becomes re:Cap (2.6 s) |
| 2.6 s | Feature | Title card: "AWS Agent Registry", chip "FLEET VIEW" (4.0 s) |
| 6.6 s | Why it matters | Teams keep building agents and nobody can say which are approved; one catalog where builders find only approved agents (9.4 s) |
| 16.0 s | How it works 1 | Each agent becomes one record in a fleet list (11.0 s) |
| 27.0 s | How it works 2 | Draft, pending approval, approved; builders find approved agents only, for example a search for invoices (11.5 s) |
| 38.5 s | How it works 3 | Deprecating a record removes it from discovery; quarantine for AgentCore Runtime agents (11.0 s) |
| 49.5 s | Result | 3 agents found, then 2 after rogue-agent is deprecated; live run about 2 minutes; monthly free tier (9.0 s) |
| 58.5 s | Try it | "Try it in the re:Cap samples", repo, folder name, AWS logo, QR code to this folder (7.8 s) |

The feature has no repeated-cycle behaviour that builds up over time, so the video has no loop scene.

Every demo fact comes from `../README.md` and `../demo-script.md`. The video does not run the demo. The commands are in `../README.md`.

## Format

Same layout as the other re:Cap videos: dark purple-and-orange background, AWS logo, chapter label (`AWS AGENT REGISTRY / <section>`), segmented progress bar (one segment per scene after the opening), re:Invent mark, rounded panel with a framed visual on the left and text on the right. No speaker badge, caption bar or voice label. `DESIGN.md` is the AWS Official style guide plus the table of reference-format overrides.

## Fonts

The font files are not in this repo because their license does not allow redistribution. Put these four files from the AWS brand kit in `assets/fonts/` before rendering, or the text falls back to a generic font:

* `AmazonEmberDisplay_Lt.woff2`
* `AmazonEmberDisplay_Rg.woff2`
* `AmazonEmberDisplay_He.woff2`
* `AmazonEmberMono_Rg.woff2`

## Re-render

Node.js 22 or later:

```bash
npx --yes hyperframes@0.10.60 check
npx --yes hyperframes@0.10.60 render --fps 30 --output r042-agent-registry-fleet-view.mp4
```

`index.html` mounts one scene per file in `compositions/` (`open`, `chrome`, `title`, `hook`, `reg`, `appr`, `off`, `res`, `land`). The QR code in `compositions/land.html` is inline SVG, generated offline.

## Sources

Read 2026-12-22 through the AWS Knowledge MCP server of the AWS agent toolkit. Cost checked against the `aws-billing-and-cost-management` skill (pricing lookup).

* Status, generally available: https://aws.amazon.com/about-aws/whats-new/2026/08/aws-agent-registry-generally-available/
* Fleet view, generally available: https://aws.amazon.com/about-aws/whats-new/2026/12/aws-agent-registry-fleet-view-governance/
* Approval lifecycle (Draft, Pending Approval, Approved or Deprecated; only Approved is discoverable): https://aws.amazon.com/blogs/machine-learning/automating-aws-agent-registry-updates-with-push-based-architecture/
* Pricing (per record and per Search, List and Get call; monthly free tier of 5,000 records and 1,000,000 Search calls): https://aws.amazon.com/bedrock/agentcore/pricing/
* Quarantine, as cited in the demo script: https://docs.aws.amazon.com/bedrock-agentcore/latest/devguide/registry-quarantining-records.html
