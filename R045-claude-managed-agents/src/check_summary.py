#!/usr/bin/env python3
# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
"""Checks the agent's summary.md against a calculation of our own (standard library only).

  python3 src/check_summary.py data/sales.csv out/summary.md
Exit 0 when the three top products by revenue all appear in summary.md (in the right order of
first appearance) and each total shows up within 0.5 percent. Exit 1 otherwise.
"""
import csv
import re
import sys


def top3(csv_path):
    totals = {}
    with open(csv_path, newline="") as f:
        for r in csv.DictReader(f):
            totals[r["product"]] = totals.get(r["product"], 0.0) + int(r["units"]) * float(r["unit_price"])
    return sorted(totals.items(), key=lambda kv: -kv[1])[:3]


def numbers(text):
    return [float(m.replace(",", "")) for m in re.findall(r"\d[\d,]*\.?\d*", text) if m.strip(",")]


def check(expected, summary):
    problems, pos = [], []
    nums = numbers(summary)
    for name, total in expected:
        i = summary.find(name)
        if i < 0:
            problems.append(f"missing product {name}")
            continue
        pos.append(i)
        if not any(abs(n - total) <= total * 0.005 for n in nums):
            problems.append(f"no total near {total:,.2f} for {name}")
    if len(pos) == 3 and pos != sorted(pos):
        problems.append("products are not in revenue order")
    return problems


if __name__ == "__main__":
    exp = top3(sys.argv[1])
    print("expected:", ", ".join(f"{n} {t:,.2f}" for n, t in exp))
    bad = check(exp, open(sys.argv[2]).read())
    for b in bad:
        print("FAIL", b)
    print("OK summary matches" if not bad else "summary does not match")
    sys.exit(1 if bad else 0)
