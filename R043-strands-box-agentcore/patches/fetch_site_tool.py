# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0

# R043: a tool that calls one of two fixed web hosts, from the AgentCore guide
# "Get started with Strands Box on AgentCore Runtime". The box decides whether each call leaves.
SITES = {
    "github": "https://api.github.com/zen",
    "example": "https://example.com",
}

@tool
def fetch_site(site: str) -> str:
    """Fetch the first 500 characters from a known site. The site is "github" or "example"."""
    import urllib.request
    url = SITES.get(site)
    if url is None:
        return f"UNKNOWN SITE: {site}"
    try:
        with urllib.request.urlopen(url, timeout=10) as r:
            return r.read(500).decode("utf-8", "replace")
    except Exception as e:
        return f"FETCH FAILED: {type(e).__name__}: {e}"

tools.append(fetch_site)
