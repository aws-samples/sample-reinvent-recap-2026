# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
"""Fetch two fixed sites from inside the box and say what happened to each.

The box sets HTTPS_PROXY to its egress gateway, and urllib follows it, so the box's policy decides
every connection. No model and no AWS call is involved: the point is the policy decision itself.
"""

import sys
import urllib.request

# The same two sites as the fetch_site tool in the AgentCore tutorial.
SITES = {
    "github": "https://api.github.com/zen",
    "example": "https://example.com",
}


def fetch(name: str) -> str:
    url = SITES.get(name)
    if url is None:
        return f"{name:8} UNKNOWN SITE"
    try:
        with urllib.request.urlopen(url, timeout=10) as r:
            body = r.read(80).decode("utf-8", "replace").strip().splitlines()[0]
            return f"{name:8} ALLOWED  HTTP {r.status}: {body}"
    except Exception as e:  # the box's refusal arrives as an ordinary network error
        return f"{name:8} BLOCKED  {type(e).__name__}: {e}"


def main() -> int:
    for name in sys.argv[1:] or list(SITES):
        print(fetch(name), flush=True)
    return 0


if __name__ == "__main__":
    sys.exit(main())
