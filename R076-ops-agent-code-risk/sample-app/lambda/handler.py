# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
"""Return one potion by id from the potions table."""

from __future__ import annotations

import os
from collections.abc import Mapping
from typing import Final

import boto3

TABLE_NAME: Final[str] = os.environ.get("TABLE_NAME", "r076-potions")
_table = boto3.resource("dynamodb").Table(TABLE_NAME)


def handler(event: Mapping[str, object], _context: object) -> dict[str, object]:
    potion_id = event.get("id")
    if not isinstance(potion_id, str) or not potion_id:
        return {"statusCode": 400, "body": "id is required"}
    item = _table.get_item(Key={"id": potion_id}).get("Item")
    if item is None:
        return {"statusCode": 404, "body": f"no potion {potion_id}"}
    return {"statusCode": 200, "body": str(item.get("name", potion_id))}
