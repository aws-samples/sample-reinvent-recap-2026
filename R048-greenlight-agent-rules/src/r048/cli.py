# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
"""Command line for the shell scripts.

python -m r048.cli stub-gateway PORT
python -m r048.cli check LOGFILE AMOUNT:LABEL [AMOUNT:LABEL ...]
python -m r048.cli delete-bucket BUCKET REGION
"""

from __future__ import annotations

import sys
from collections.abc import Sequence
from pathlib import Path
from typing import TYPE_CHECKING

from r048 import decisions, stub_gateway

if TYPE_CHECKING:
    from mypy_boto3_s3.type_defs import ObjectIdentifierTypeDef


def delete_bucket(bucket: str, region: str) -> int:
    """Deletes every object version and delete marker, then the bucket (it is versioned)."""
    import boto3
    from botocore.exceptions import ClientError

    s3 = boto3.Session(region_name=region).client("s3")
    try:
        for page in s3.get_paginator("list_object_versions").paginate(Bucket=bucket):
            keys: list[ObjectIdentifierTypeDef] = [
                {"Key": v["Key"], "VersionId": v["VersionId"]}
                for v in [*page.get("Versions", []), *page.get("DeleteMarkers", [])]
                if "Key" in v and "VersionId" in v
            ]
            if keys:
                s3.delete_objects(Bucket=bucket, Delete={"Objects": keys, "Quiet": True})
        s3.delete_bucket(Bucket=bucket)
    except ClientError as err:
        code = err.response.get("Error", {}).get("Code", "")
        if code == "NoSuchBucket":
            print(f"GONE  s3://{bucket} (was not there)")
            return 0
        print(f"could not delete s3://{bucket}: {code}", file=sys.stderr)
        return 1
    print(f"deleted s3://{bucket} and every object version in it")
    return 0


def main(argv: Sequence[str]) -> int:
    match list(argv):
        case ["stub-gateway", port]:
            print(f"stub gateway on http://127.0.0.1:{port}/mcp", flush=True)
            stub_gateway.serve(int(port))
            return 0
        case ["check", logfile, *wanted] if wanted:
            found = decisions.parse(Path(logfile).read_text().splitlines())
            report = decisions.check(found, [decisions.Expectation.parse(w) for w in wanted])
            print("\n".join(report))
            return 0 if all(line.startswith("PASS") for line in report) else 1
        case ["delete-bucket", bucket, region]:
            return delete_bucket(bucket, region)
        case _:
            print(__doc__, file=sys.stderr)
            return 2


if __name__ == "__main__":
    raise SystemExit(main(sys.argv[1:]))
