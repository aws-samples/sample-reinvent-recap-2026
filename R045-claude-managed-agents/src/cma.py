#!/usr/bin/env python3
# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
"""A small Claude Managed Agents for Amazon Bedrock client (standard library only).

* SigV4 signing with the signing service "bedrock", as the docs describe.
* Credentials come from `aws configure export-credentials --format process` (so SSO, profiles and
  role chains all work). They are held in memory and never printed.
* Only IAM ROLE credentials are accepted by the API (users and root get HTTP 403).

Docs: https://docs.aws.amazon.com/bedrock/latest/userguide/claude-managed-agents-bedrock-api-reference.html
"""
import datetime
import hashlib
import hmac
import json
import subprocess
import time
import urllib.error
import urllib.parse
import urllib.request

HEADERS = {
    "content-type": "application/json",
    "anthropic-version": "2023-06-01",
    "anthropic-beta": "managed-agents-2026-04-01",
}


class ApiError(Exception):
    def __init__(self, method, path, status, body):
        super().__init__(f"{method} {path}: HTTP {status} {body}")
        self.status = status
        self.body = body


def base_url(region):
    return f"https://bedrock.{region}.amazonaws.com/anthropic/v1"


def load_credentials():
    """Returns {'key', 'secret', 'token'} from the AWS CLI's credential chain."""
    out = subprocess.run(["aws", "configure", "export-credentials", "--format", "process"],
                         check=True, capture_output=True, text=True).stdout
    c = json.loads(out)
    return {"key": c["AccessKeyId"], "secret": c["SecretAccessKey"], "token": c.get("SessionToken", "")}


def _hmac(key, msg):
    return hmac.new(key, msg.encode(), hashlib.sha256).digest()


def sign(method, url, body, creds, region, now=None, service="bedrock"):
    """Returns the headers (including Authorization) for one SigV4-signed request."""
    u = urllib.parse.urlsplit(url)
    now = now or datetime.datetime.now(datetime.timezone.utc)
    amz_date = now.strftime("%Y%m%dT%H%M%SZ")
    day = now.strftime("%Y%m%d")
    payload_hash = hashlib.sha256(body or b"").hexdigest()
    query = "&".join(
        f"{urllib.parse.quote(k, safe='-_.~')}={urllib.parse.quote(v, safe='-_.~')}"
        for k, v in sorted(urllib.parse.parse_qsl(u.query, keep_blank_values=True)))
    # Non-S3 services double-encode each path segment.
    path = urllib.parse.quote(u.path or "/", safe="/-_.~")
    hdrs = {"host": u.netloc, "x-amz-date": amz_date}
    if creds.get("token"):
        hdrs["x-amz-security-token"] = creds["token"]
    names = sorted(hdrs)
    canonical = "\n".join([
        method, urllib.parse.quote(path, safe="/-_.~"), query,
        "".join(f"{n}:{hdrs[n]}\n" for n in names), ";".join(names), payload_hash])
    scope = f"{day}/{region}/{service}/aws4_request"
    to_sign = "\n".join(["AWS4-HMAC-SHA256", amz_date, scope, hashlib.sha256(canonical.encode()).hexdigest()])
    k = _hmac(("AWS4" + creds["secret"]).encode(), day)
    for part in (region, service, "aws4_request"):
        k = _hmac(k, part)
    sig = hmac.new(k, to_sign.encode(), hashlib.sha256).hexdigest()
    out = dict(HEADERS)
    out.update({"x-amz-date": amz_date, "Authorization":
                f"AWS4-HMAC-SHA256 Credential={creds['key']}/{scope}, SignedHeaders={';'.join(names)}, Signature={sig}"})
    if creds.get("token"):
        out["x-amz-security-token"] = creds["token"]
    return out


class Api:
    def __init__(self, region, creds=None):
        self.region = region
        self.base = base_url(region)
        self.creds = creds or load_credentials()

    def _req(self, method, path, body=None):
        data = json.dumps(body).encode() if body is not None else None
        url = f"{self.base}/{path}"
        return urllib.request.Request(url, data=data, method=method,
                                      headers=sign(method, url, data, self.creds, self.region))

    def call(self, method, path, body=None, retries=3):
        # Retry only what changed nothing (503/529). Creates are not idempotent, so never retry a 500.
        for attempt in range(retries):
            try:
                with urllib.request.urlopen(self._req(method, path, body), timeout=90) as r:
                    text = r.read()
                return json.loads(text) if text else {}
            except urllib.error.HTTPError as e:
                detail = e.read().decode()
                if e.code in (503, 529) and attempt < retries - 1:
                    time.sleep(2 ** attempt)
                    continue
                raise ApiError(method, path, e.code, detail) from None

    def stream(self, path):
        """Open an SSE stream; iterate the result for events (None for keepalive comments)."""
        req = self._req("GET", path)
        req.add_header("Accept", "text/event-stream")
        return parse_sse(urllib.request.urlopen(req, timeout=60))

    def list_all(self, path):
        out, page = [], None
        sep = "&" if "?" in path else "?"
        while True:
            r = self.call("GET", path + (f"{sep}page={urllib.parse.quote(page)}" if page else ""))
            out += r.get("data", [])
            page = r.get("next_page")
            if not page:
                return out


def parse_sse(lines):
    """Yields one dict per `data:` block and None for each `:comment` line."""
    data = []
    for raw in lines:
        line = raw.decode().rstrip("\r\n") if isinstance(raw, bytes) else raw.rstrip("\r\n")
        if line.startswith(":"):
            yield None
        elif line.startswith("data:"):
            data.append(line[5:].lstrip())
        elif not line and data:
            yield json.loads("\n".join(data))
            data = []


def _text(content):
    if isinstance(content, str):
        return content
    if isinstance(content, list):
        return " ".join(p.get("text", "") if isinstance(p, dict) else str(p) for p in content)
    return json.dumps(content)


def format_event(ev, t0=None):
    """One readable timeline line for an event, or None for events not worth showing."""
    kind = ev.get("type", "?")
    one = lambda s, n=110: " ".join(str(s).split())[:n]
    if kind == "agent.message":
        return "AGENT   " + one(_text(ev.get("content")), 300)
    if kind == "agent.thinking":
        return "PLAN    (reasoning)"
    if kind == "agent.tool_use":
        inp = ev.get("input", {})
        detail = inp.get("command") or inp.get("file_path") or inp.get("path") or json.dumps(inp)
        return f"TOOL    {ev.get('name', '?')}: {one(detail)}"
    if kind == "user.tool_result":
        flag = " (error)" if ev.get("is_error") else ""
        return f"RESULT{flag}  {one(_text(ev.get('content')))}"
    if kind == "session.status_running":
        return "STATUS  running"
    if kind == "session.status_idle":
        return f"STATUS  idle ({(ev.get('stop_reason') or {}).get('type', '?')})"
    if kind == "session.error":
        return "ERROR   " + one(json.dumps(ev.get("error", ev)), 300)
    return None
