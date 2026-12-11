# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
"""Turn AWS Budgets alert messages (as delivered to SQS by SNS) into one line each.

    aws sqs receive-message ... --output json | python3 parse_alerts.py BUDGET_LIMIT_USD

Prints "ALERT ..." per message, then "DONE" if one of them is the 100% alert, else an empty line.
AI cost budget alerts state the threshold and the spend in dollars, for example:
  "...budget is greater than $0.05 for the current day. The AI Cost associated with this budget is $0.08."
"""
import json
import re
import sys

# A number is digits with an optional fraction, so "$." or "$0.08." never reaches float().
NUM = r"([0-9]+(?:\.[0-9]+)?)"


def printable(text: str) -> str:
    """Drop control characters so a message body cannot send escape sequences to the terminal."""
    return "".join(c for c in text if c.isprintable())


def parse(messages_json: str, limit: float) -> tuple[list[str], bool]:
    data = json.loads(messages_json or "{}")
    lines: list[str] = []
    hit100 = False
    for m in data.get("Messages", []):
        body = str(m.get("Body", ""))
        thr = re.search(r"greater than \$" + NUM, body)
        cur = re.search(r"associated with this budget is \$" + NUM, body)
        pct = re.search(r"greater than " + NUM + r"\s*%", body)
        if thr:
            share = float(thr.group(1)) / limit * 100 if limit else 0
            now = cur.group(1) if cur else "?"
            lines.append(f"ALERT threshold ${thr.group(1)} (about {share:.0f}% of the budget) crossed; AI cost now ${now}")
            hit100 = hit100 or share >= 99.5
        else:
            text = printable(" ".join(l.strip() for l in body.splitlines() if l.strip()))
            lines.append("ALERT " + text[:300])
            hit100 = hit100 or bool(pct and float(pct.group(1)) >= 100)
    return lines, hit100


if __name__ == "__main__":
    arg = sys.argv[1] if len(sys.argv) > 1 else ""
    limit = float(arg) if re.fullmatch(NUM, arg) else 0.0
    lines, hit100 = parse(sys.stdin.read(), limit)
    for line in lines:
        print(line)
    print("DONE" if hit100 else "")
