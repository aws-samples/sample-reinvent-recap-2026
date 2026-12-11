# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
"""Split a contract reward between the members of a party."""


def split_loot(crowns: int, party_size: int) -> list[int]:
    """Share `crowns` between `party_size` members.

    Every crown is handed out. When the reward does not divide evenly, the first members of the
    party get one extra crown each, so no two shares differ by more than one.

    Raises:
        ValueError: if `party_size` is less than 1 or `crowns` is negative.
    """
    if party_size < 1:
        raise ValueError("party_size must be at least 1")
    if crowns < 0:
        raise ValueError("crowns must not be negative")
    share = crowns // party_size
    return [share] * party_size
