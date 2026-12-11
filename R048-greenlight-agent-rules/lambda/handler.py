# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
"""The `issue_refund` tool behind the gateway. It only records the refund; no money moves.

The gateway passes the tool arguments as the event (see "Lambda function input format" in the
AgentCore Gateway guide). Policies run before this code, so a denied call never reaches it.

This handler does not enforce the SOP: any positive amount is recorded. The gateway policy is the
only control. If you copy this tool, add the business checks here too.
"""

from __future__ import annotations

import json
import uuid
from collections.abc import Mapping


def handler(event: Mapping[str, object], context: object) -> dict[str, object]:
    """Returns a refund receipt, or an error object when the arguments are malformed."""
    amount = event.get("amount")
    order_id = event.get("order_id")
    approved_by = event.get("approved_by")
    if not isinstance(amount, int | float) or isinstance(amount, bool) or amount <= 0:
        return {"status": "REJECTED", "reason": "amount must be a positive number"}
    if not isinstance(order_id, str) or not order_id:
        return {"status": "REJECTED", "reason": "order_id is required"}
    receipt: dict[str, object] = {
        "status": "REFUNDED",
        "refund_id": f"rf-{uuid.uuid4().hex[:10]}",
        "order_id": order_id,
        "amount_usd": amount,
        "approved_by": approved_by if isinstance(approved_by, str) else None,
    }
    print(json.dumps({"event": "refund_issued", **receipt}))
    return receipt
