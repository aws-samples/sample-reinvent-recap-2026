# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
import pytest

from loot import split_loot


def test_even_split() -> None:
    assert split_loot(9, 3) == [3, 3, 3]


def test_every_crown_is_handed_out() -> None:
    assert split_loot(10, 3) == [4, 3, 3]
    assert sum(split_loot(101, 4)) == 101


def test_empty_party_is_rejected() -> None:
    with pytest.raises(ValueError):
        split_loot(10, 0)
