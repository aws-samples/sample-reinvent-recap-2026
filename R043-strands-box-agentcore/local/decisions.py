# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
"""Print one line per Box policy decision.

    python3 decisions.py <records.jsonl> [--net] [--cause]   a local box's decision log
    agentcore logs runtime ... | python3 decisions.py - [--net] [--cause]

Each line is: verdict, action, resource, rule (and cause with --cause). --net keeps only network
decisions. Standard library only, so it runs with the system python3 (3.9). The local layout
follows the jq example in the Strands Box getting-started guide
(resourceLogs[].scopeLogs[].logRecords[].attributes[]).
"""

import json
import sys


def _value(v):
    """Turn one OTLP AnyValue into a plain Python value."""
    if not isinstance(v, dict):
        return v
    for key in ("stringValue", "intValue", "boolValue", "doubleValue"):
        if key in v:
            return v[key]
    if "arrayValue" in v:
        return " ".join(str(_value(x)) for x in v["arrayValue"].get("values", []))
    return None


def _records(line):
    """Yield the attribute dicts in one line, in either format this demo reads.

    * A box's own records.jsonl (local): one OTLP export per line, attributes as key/value lists.
    * `agentcore logs runtime` (deployed): "<timestamp>  {json}", attributes as a plain object.
    """
    start = line.find("{")
    if start < 0:
        return
    try:
        doc = json.loads(line[start:])
    except ValueError:
        return
    if not isinstance(doc, dict):
        return
    for rl in doc.get("resourceLogs") or []:
        for sl in rl.get("scopeLogs") or []:
            for rec in sl.get("logRecords") or []:
                yield {a.get("key"): _value(a.get("value")) for a in rec.get("attributes") or []}
    if isinstance(doc.get("attributes"), dict):
        yield doc["attributes"]


def decisions(lines):
    """Yield a dict of attributes for every record that carries a policy verdict.

    CloudWatch holds each decision twice, as a log record and as a span with the same
    strands.box.request.id, so a (request ID, action) pair that was already printed is skipped.
    """
    seen = set()
    for line in lines:
        for attrs in _records(line.strip()):
            if not attrs.get("strands.box.policy.verdict"):
                continue
            rid = attrs.get("strands.box.request.id")
            if rid:
                # One request ID covers its net:connect and its http:request, so key on both.
                key = (rid, attrs.get("strands.box.policy.action"))
                if key in seen:
                    continue
                seen.add(key)
            yield attrs


def describe(a, cause=False):
    resource = (
        a.get("strands.box.policy.resource")
        or a.get("server.address")
        or a.get("file.path")
        or a.get("process.command_args")
        or ""
    )
    line = "{:<7} {:<13} {:<28} {}".format(
        a.get("strands.box.policy.verdict", ""),
        a.get("strands.box.policy.action", ""),
        str(resource),
        a.get("strands.box.policy.rule", ""),
    )
    if cause:
        line += "  " + str(a.get("strands.box.policy.cause", ""))
    return line.rstrip()


def run(f, net_only, cause):
    n = 0
    for a in decisions(f):
        action = str(a.get("strands.box.policy.action", ""))
        if net_only and not (action.startswith("net:") or action.startswith("http:")):
            continue
        print(describe(a, cause))
        n += 1
    return n


def main(argv):
    if not argv:
        print(__doc__.strip(), file=sys.stderr)
        return 2
    net_only, cause = "--net" in argv[1:], "--cause" in argv[1:]
    if argv[0] == "-":
        n = run(sys.stdin, net_only, cause)
    else:
        with open(argv[0], encoding="utf-8") as f:
            n = run(f, net_only, cause)
    return 0 if n else 1


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
