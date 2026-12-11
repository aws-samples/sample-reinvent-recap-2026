# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
from shop.pricing import order_total


def test_small_order_has_no_discount():
    assert order_total(3, 7.0) == 21.0


def test_ten_items_get_the_discount():
    assert order_total(10, 7.0) == 63.0


def test_large_order_gets_the_discount():
    assert order_total(20, 5.0) == 90.0
