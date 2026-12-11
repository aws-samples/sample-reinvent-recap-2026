# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
"""The ground truth: docs/metric_definitions.md computed with pandas from the same CSVs."""

from __future__ import annotations

import datetime as dt
from dataclasses import dataclass
from pathlib import Path

import pandas as pd

ACTIVE_WINDOW_DAYS = 90
FISCAL_YEAR_START_MONTH = 2  # fiscal year starts on 1 February


@dataclass(frozen=True, slots=True)
class Quarter:
    start: dt.date
    end: dt.date  # inclusive

    @property
    def label(self) -> str:
        return f"{self.start.isoformat()} to {self.end.isoformat()}"


@dataclass(frozen=True, slots=True)
class Expected:
    quarter: Quarter
    active_customers: int
    net_revenue: float
    naive_gross_calendar: float  # what a guess with common defaults computes, for the talk track


def _add_months(day: dt.date, months: int) -> dt.date:
    total = day.year * 12 + (day.month - 1) + months
    return dt.date(total // 12, total % 12 + 1, 1)


def last_fiscal_quarter(reporting: dt.date) -> Quarter:
    """Most recent fiscal quarter (Feb/May/Aug/Nov starts) that fully ended before `reporting`."""
    offset = (reporting.month - FISCAL_YEAR_START_MONTH) % 3
    current_start = _add_months(dt.date(reporting.year, reporting.month, 1), -offset)
    start = _add_months(current_start, -3)
    return Quarter(start=start, end=current_start - dt.timedelta(days=1))


def last_calendar_quarter(reporting: dt.date) -> Quarter:
    offset = (reporting.month - 1) % 3
    current_start = _add_months(dt.date(reporting.year, reporting.month, 1), -offset)
    return Quarter(start=_add_months(current_start, -3), end=current_start - dt.timedelta(days=1))


def load_frames(data_dir: Path) -> tuple[pd.DataFrame, pd.DataFrame]:
    customers = pd.read_csv(data_dir / "customers.csv", dtype={"is_test_account": str})
    orders = pd.read_csv(data_dir / "orders.csv", parse_dates=["order_date"])
    return customers, orders


def expected(customers: pd.DataFrame, orders: pd.DataFrame, reporting: dt.date) -> Expected:
    """Apply the three definitions. Inputs are read-only borrows; filters build new frames."""
    quarter = last_fiscal_quarter(reporting)
    window_start = pd.Timestamp(reporting - dt.timedelta(days=ACTIVE_WINDOW_DAYS - 1))
    real = customers[customers["is_test_account"].str.lower() != "true"]["customer_id"]
    recent = orders[
        (orders["status"] == "completed")
        & (orders["order_date"] >= window_start)
        & (orders["order_date"] <= pd.Timestamp(reporting))
    ]
    active = set(recent["customer_id"]) & set(real)
    in_quarter = orders[
        (orders["order_date"] >= pd.Timestamp(quarter.start))
        & (orders["order_date"] <= pd.Timestamp(quarter.end))
        & (orders["status"].isin(["completed", "refunded"]))
        & (orders["customer_id"].isin(active))
    ]
    net = in_quarter["gross_amount"].sum() - in_quarter["refund_amount"].sum()
    net -= in_quarter["tax_amount"].sum()
    cal = last_calendar_quarter(reporting)
    naive = orders[
        (orders["order_date"] >= pd.Timestamp(cal.start)) & (orders["order_date"] <= pd.Timestamp(cal.end))
    ]["gross_amount"].sum()
    return Expected(
        quarter=quarter,
        active_customers=len(active),
        net_revenue=round(float(net), 2),
        naive_gross_calendar=round(float(naive), 2),
    )
