# R049 video: an agent that knows what "active customer" means

`r049-aws-context-agent.mp4` is a 67-second, 16:9 (1920x1080, 30 fps) silent video for customer presentations. It opens with the re:Invent wordmark turning into re:Cap, then shows AWS Context: ask three people what "active customer" means and you get different answers, and an agent picks one without saying which. AWS Context builds an Agent Context, a graph of your business terms from AWS Glue table metadata and your documents in an Amazon Bedrock knowledge base, and agents read it through a hosted MCP (Model Context Protocol) server. Two Strands agents then answer the same question over the same Amazon Athena tables, and only the one with AWS Context uses the finance team's definitions, matches the pandas check and cites the definitions file.

## Scenes

| Time | Scene | Section |
|---|---|---|
| 0.0 to 2.6 s | Opening: re:Invent turns into re:Cap | |
| 2.6 to 6.8 s | Title card: "AWS Context", generally available | Feature |
| 6.8 to 15.8 s | Three answers to "active customer"; the agent picks one silently. Then: finance writes the rules once, every agent uses them | Why it matters |
| 15.8 to 26.8 s | One graph of your business terms: Glue tables and the knowledge base document linked in an Agent Context | How it works |
| 26.8 to 38.3 s | Agents ask it through MCP: `context___AgenticRetrieve` returns the three definitions and the source file | How it works |
| 38.3 to 49.8 s | Same question, two agents: calendar Q3 and no source against fiscal Q3 and a cited document; a three-run loop (marked ILLUSTRATION, no figures) shows A's answer moving between runs while B's stays put (`../demo-script.md`, Reset between runs) | How it works |
| 49.8 to 58.8 s | Result from the verified run on 8 December 2026: Agent A $16,887.05, Agent B $10,976.03, matching the pandas check; graph from AWS tables free, agent work USD 0.04 per agent unit | Result |
| 58.8 to 66.6 s | Closing card: "Try it in the re:Cap samples", with a QR code to this folder on GitHub | Try it |

Each text stays on screen at least 0.5 s plus 0.3 s per word after it has fully appeared. All reading text is 28 px or larger. Every number comes from `../README.md` and `../demo-script.md`; the commands to run the demo are in `../README.md`. The video does not run the demo.

## Format

The layout follows the re:Invent recap reference video: black opening with the wordmark, dark purple-and-orange background, header with the AWS logo, a chapter label (`AWS CONTEXT / <section>`), a segmented progress bar (one segment per scene, 7 in total) and the re:Invent mark, then a rounded panel with a framed visual on the left and text on the right. `DESIGN.md` is the AWS Official style guide plus a table of where the reference format overrides it.

## Fonts

All text is set in Amazon Ember Display (Heavy for headlines, the wordmark and the chapter label; Regular for subtitles; Light for the header mark) and Amazon Ember Mono Regular (tags, file and tool names). The font files are not in this repo because their license does not allow redistribution. Put these four files from the AWS brand kit in `assets/fonts/` before rendering, or the text falls back to a generic font:

* `AmazonEmberDisplay_Lt.woff2`
* `AmazonEmberDisplay_Rg.woff2`
* `AmazonEmberDisplay_He.woff2`
* `AmazonEmberMono_Rg.woff2`

## Re-render

Node.js 22 or later:

```bash
npx --yes hyperframes@0.10.60 check
npx --yes hyperframes@0.10.60 render --fps 30 --output r049-aws-context-agent.mp4
```

Sources: `index.html` mounts one scene per file in `compositions/` (`open`, `chrome`, `title`, `hook`, `graph`, `mcp`, `ask`, `click`, `land`). `chrome` draws the background, header and progress bar for the whole video. `assets/aws-logo.svg` is the AWS logo; the QR code in `compositions/land.html` is inline SVG, generated offline.

## Sources (read 22 December 2026)

* Status "generally available": [AWS Context is now generally available](https://aws.amazon.com/about-aws/whats-new/2026/12/aws-context-is-now-generally-available/) (What's New).
* Cost: [AWS Context pricing](https://aws.amazon.com/data/context/pricing/): context graph creation and storage for supported AWS structured data services is free; agentic operations are USD 0.04 per agent unit, with 3,750 agent units free in the first 30 days.
* Demo result and mechanism: `../README.md` (verified run, us-west-2, 8 December 2026) and `../demo-script.md`.
