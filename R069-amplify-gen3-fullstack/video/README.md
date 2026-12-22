# R069 video: hosting, a PostgreSQL database and sign-in in one service

`r069-amplify-gen3-fullstack.mp4` is a 65.6-second, 16:9 (1920x1080, 30 fps) silent video for customer presentations. It opens with the re:Invent wordmark turning into re:Cap, then shows, in order:

| Time | Scene | Content |
|---|---|---|
| 0.0 to 2.6 s | Opening | re:Invent wordmark turns into re:Cap |
| 2.6 to 6.6 s | Feature | "The new AWS Amplify", with the AVAILABLE NOW chip |
| 6.6 to 15.8 s | Why it matters | A new app needs a host, a database and sign-in; Amplify brings the three together |
| 15.8 to 26.8 s | How it works 1 | One service: hosting, PostgreSQL, sign-in, and a generated Data API |
| 26.8 to 37.8 s | How it works 2 | One SQL migration turns on row-level security (rows readable only by their owner) |
| 37.8 to 48.8 s | How it works 3 | The same `GET /rest/notes` request: Alice and Bob each get their own note, no sign-in gets error 42501 |
| 48.8 to 57.8 s | Result | 1 note for Alice, 1 for Bob, 0 rows shared; local run $0; Basic plan $0 a month |
| 57.8 to 65.6 s | Try it | "Try it in the re:Cap samples", folder name, AWS logo, QR code to this folder on GitHub |

Each text stays on screen at least 0.5 s plus 0.3 s per word after it has fully appeared. All reading text is 28 px or larger. The video does not run the demo; numbers and names come from `../README.md` and `../demo-script.md`. The commands to run the demo are in `../README.md`.

## Format

Same reference format as the other re:Cap videos: black opening, dark purple-and-orange background, header with the AWS logo, a chapter label (`AWS AMPLIFY / <section>`), a segmented progress bar (7 segments) and the re:Invent mark, then a rounded panel with a framed visual on the left and text on the right. `DESIGN.md` is the AWS Official style guide plus a table of where the reference format overrides it.

## Fonts

All text is set in Amazon Ember Display and Amazon Ember Mono. The font files are not in this repo because their license does not allow redistribution. Put these four files from the AWS brand kit in `assets/fonts/` before rendering, or the text falls back to a generic font:

* `AmazonEmberDisplay_Lt.woff2`
* `AmazonEmberDisplay_Rg.woff2`
* `AmazonEmberDisplay_He.woff2`
* `AmazonEmberMono_Rg.woff2`

## Re-render

Node.js 22 or later:

```bash
npx --yes hyperframes@0.10.60 check
npx --yes hyperframes@0.10.60 render --fps 30 --output r069-amplify-gen3-fullstack.mp4
```

`index.html` mounts one scene per file in `compositions/`. `chrome` draws the background, header and progress bar. `assets/aws-logo.svg` is the AWS logo; the QR code in `compositions/land.html` is inline SVG, generated offline.

## Sources

Read on 2026-12-22 through the AWS Knowledge MCP server of the AWS agent toolkit:

* Status (available now): [Reintroducing AWS Amplify for web apps that go live in under a minute](https://aws.amazon.com/about-aws/whats-new/2026/11/reintroducing-aws-amplify-for-web-apps/), posted Nov 30, 2026. Checked against the `aws-amplify` skill (Gen 3, "free on the Basic plan").
* Cost (Basic plan $0 a month, "You are never billed for Amplify on Basic"): [AWS Amplify pricing](https://aws.amazon.com/amplify/pricing/). Checked with the `aws-billing-and-cost-management` skill (pricing lookup) and the `aws-amplify` skill. Other AWS services the app uses bill at their own rates.
* Local run $0, no AWS account, and all demo numbers: `../README.md` (Cost section) and `../demo-script.md`.
