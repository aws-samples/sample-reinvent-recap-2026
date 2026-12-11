# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
"""parse_alerts.py must recognise the real alert wording (captured from a run on 7 December 2026)."""
import json
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from parse_alerts import parse  # noqa: E402

REAL = ("AWS Budget Notification December 07, 2026 AWS Account 123456789012 Dear AWS Customer, "
        "You requested that we alert you when the AI Cost associated with your r074-ai-daily-bedrock budget "
        "is greater than ${thr} for the current day. The AI Cost associated with this budget is $0.08.")


def msgs(*bodies):
    return json.dumps({"Messages": [{"Body": b} for b in bodies]})


def main():
    lines, done = parse(msgs(REAL.replace("{thr}", "0.03")), 0.05)
    assert not done and "about 60% of the budget" in lines[0] and "now $0.08" in lines[0], lines
    lines, done = parse(msgs(REAL.replace("{thr}", "0.03"), REAL.replace("{thr}", "0.05")), 0.05)
    assert done and len(lines) == 2, lines
    lines, done = parse(msgs("something unexpected"), 0.05)
    assert not done and lines[0].startswith("ALERT something"), lines
    lines, done = parse("{}", 0.05)
    assert lines == [] and not done
    lines, done = parse(msgs("budget is greater than $. today"), 0.05)
    assert not done and lines[0].startswith("ALERT "), lines
    lines, done = parse(msgs("evil \x1b[2J\x07text"), 0.05)
    assert "\x1b" not in lines[0] and "\x07" not in lines[0], lines


if __name__ == "__main__":
    main()
    print("ok")
