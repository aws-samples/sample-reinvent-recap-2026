# R036 video: the first query answers before a workgroup would exist

`r036-redshift-express.mp4` is a 66-second, 16:9 (1920x1080, 30 fps) silent video for customer presentations. It shows Amazon Redshift Serverless with express configuration: one regional endpoint named `express-default` that answers a query over an AWS Glue Data Catalog table with no workgroup, network or capacity to set up first, and that bills only while queries run (the one pricing statement, in the Result scene). It opens with the re:Invent wordmark turning into re:Cap and ends on the re:Cap samples card with a QR code to this folder.

## Scenes

| Time | Section | What it shows |
|---|---|---|
| 0.0 to 2.6 s | Opening | The re:Invent wordmark turns into re:Cap |
| 2.6 to 7.0 s | Feature | "Express configuration", new in Amazon Redshift Serverless: your first query result in about 2 seconds |
| 7.0 to 16.0 s | Why it matters | One question for your data, but first you wait for a database (network, subnets, security group, workgroup, admin secret and GRANT, 82 s on this demo's run). With express you ask now, with nothing to build first |
| 16.0 to 27.5 s | How it works | One endpoint, already there: `express-default`, turned on once per Region. Two queries in a row against it (1.81 s, then 1.79 s over 100,000 rows) with 0 s of setup in between |
| 27.5 to 38.5 s | How it works | Your data stays where it is: Amazon S3 Parquet file, AWS Glue Data Catalog table, express reads it in place (100,000 rows in 1.79 s) |
| 38.5 to 49.5 s | How it works | Your IAM role is the login: no database password, no admin secret, no GRANT on the catalog |
| 49.5 to 58.5 s | Result | Setup before the first query: 82 s for the classic workgroup, 0 s for express; first result in 1.81 s (measured 8 Dec 2026, us-west-2). Billing: per second, 60-second minimum, nothing when idle |
| 58.5 to 66.3 s | Try it | "Available now", "Try it in the re:Cap samples", this folder name and a QR code to it |

Each text stays on screen at least 0.5 s plus 0.3 s per word after it has fully appeared. All reading text is 28 px or larger.

Every number comes from `../README.md` ("Real output") and `../demo-script.md`. The video does not run the demo; the commands to run it are in `../README.md`.

## Format

The layout follows the re:Invent recap reference video: black opening with the wordmark, dark purple-and-orange background, header with the AWS logo, a chapter label (`AMAZON REDSHIFT / <section>`), a segmented progress bar (one segment per scene, 7 in total) and the re:Invent mark, then a rounded panel with a framed visual on the left and text on the right. `DESIGN.md` is the AWS Official style guide plus a table of where the reference format overrides it.

## Fonts

All text is set in Amazon Ember Display (Heavy for headlines, the wordmark and the chapter label; Regular for subtitles; Light for the header mark) and Amazon Ember Mono Regular (tags, frame labels). The font files are not in this repo because their license does not allow redistribution. Put these four files from the AWS brand kit in `assets/fonts/` before rendering, or the text falls back to a generic font:

* `AmazonEmberDisplay_Lt.woff2`
* `AmazonEmberDisplay_Rg.woff2`
* `AmazonEmberDisplay_He.woff2`
* `AmazonEmberMono_Rg.woff2`

## Re-render

Node.js 22 or later:

```bash
npx --yes hyperframes@0.10.60 check
npx --yes hyperframes@0.10.60 render --fps 30 --output r036-redshift-express.mp4
```

Sources: `index.html` mounts one scene per file in `compositions/` (`open`, `chrome`, `title`, `hook`, `ep`, `lake`, `iam`, `click`, `land`). `chrome` draws the background, header and progress bar for the whole video. `assets/aws-logo.svg` is the AWS logo; the QR code in `compositions/land.html` is inline SVG, generated offline.

## Sources

Read 2026-12-22 through the AWS Knowledge MCP server of the AWS agent toolkit, checked against the `redshift-guide` and `aws-billing-and-cost-management` agent skills:

* Status "Available now" (available in all AWS commercial Regions where Amazon Redshift Serverless is available): [What's new: Amazon Redshift Serverless now lets you run SQL within seconds with no setup](https://aws.amazon.com/about-aws/whats-new/2026/12/redshift-serverless-express-configuration/)
* "About 2 seconds", no VPCs, subnets or security groups, the `express-default` endpoint: [Amazon Redshift Serverless with express configuration](https://docs.aws.amazon.com/redshift/latest/mgmt/serverless-express-configuration.html), [How the express configuration differs](https://docs.aws.amazon.com/redshift/latest/mgmt/serverless-express-differences.html)
* Billing per second with a 60-second minimum, nothing while the endpoint is idle: [Capacity and billing](https://docs.aws.amazon.com/redshift/latest/mgmt/serverless-express-capacity-billing.html), [Amazon Redshift FAQs](https://aws.amazon.com/redshift/faqs/), [Amazon Redshift pricing](https://aws.amazon.com/redshift/pricing/)
* Measured times and row counts: this demo's `../README.md`, run of 8 Dec 2026 in us-west-2
