#!/usr/bin/env python3
# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
"""Writes data/sales.csv: 600 deterministic orders for 8 products (standard library only).

The same seed always gives the same file, so verify.sh can check the agent's answer against a
calculation of its own. Run: python3 data/make_sales.py
"""
import csv
import os
import random

PRODUCTS = [
    ("Aurora Laptop", 1299.00),
    ("Nimbus Phone", 799.00),
    ("Orbit Watch", 349.00),
    ("Pulse Earbuds", 129.00),
    ("Atlas Tablet", 549.00),
    ("Echo Speaker", 99.00),
    ("Beacon Camera", 199.00),
    ("Spark Charger", 29.00),
]


def rows(seed=45, n=600):
    rnd = random.Random(seed)
    for i in range(1, n + 1):
        name, price = rnd.choices(PRODUCTS, weights=[3, 5, 4, 6, 3, 5, 4, 8])[0]
        month = rnd.randint(1, 12)
        day = rnd.randint(1, 28)
        yield [f"ORD-{i:04d}", f"2026-{month:02d}-{day:02d}", name, rnd.randint(1, 5), f"{price:.2f}"]


if __name__ == "__main__":
    path = os.path.join(os.path.dirname(os.path.abspath(__file__)), "sales.csv")
    with open(path, "w", newline="") as f:
        w = csv.writer(f)
        w.writerow(["order_id", "date", "product", "units", "unit_price"])
        w.writerows(rows())
    print(f"wrote {path}")
