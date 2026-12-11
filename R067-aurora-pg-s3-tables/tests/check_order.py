# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
"""teardown.sh deletes in the tutorial's cleanup order."""
import os

src = open(os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "teardown.sh")).read()
body = src[src.index("teardown_all() {"):src.index("  # report")]
order = ["delete-integration", "delete-table ", "delete-namespace", "delete-table-bucket",
         "delete-db-instance", "delete-db-cluster ", "delete-db-cluster-parameter-group"]
pos = [body.index(k) for k in order]
assert pos == sorted(pos), dict(zip(order, pos))
