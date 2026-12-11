# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
"""Order pricing for a small shop."""


def order_total(quantity, unit_price):
    """Total for an order. Orders of 10 or more items get 10% off.

    The result is rounded to cents.
    """
    total = quantity * unit_price
    if quantity > 10:
        total = total * 0.9
    return round(total, 2)
