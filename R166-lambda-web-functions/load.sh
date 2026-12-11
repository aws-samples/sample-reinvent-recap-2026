#!/usr/bin/env bash
# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
# Open many long-lived streaming requests at once and report which execution environment held each.
#
#   ./load.sh BASE_URL [TOTAL] [PARALLEL] [SECONDS]
#   ./load.sh http://127.0.0.1:3000              300 streams, up to 200 open at once, 30 s each
#
# Each request is a server-sent events stream (/api/events) that stays open until curl's --max-time.
# Every event names the environment that sent it and how many streams that environment holds, so
# the streams themselves show how the load was spread. (Sampling /api/stats separately would not:
# Lambda routes each request independently, so a separate request usually lands elsewhere.)
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=../_shared/lib/common.sh
source "$HERE/../_shared/lib/common.sh"
require_cmd curl node

BASE="${1:?usage: load.sh BASE_URL [TOTAL] [PARALLEL] [SECONDS]}"; BASE="${BASE%/}"
TOTAL="${2:-300}"; PARALLEL="${3:-200}"; SECS="${4:-30}"
[[ "$TOTAL" =~ ^[0-9]{1,4}$ && "$PARALLEL" =~ ^[0-9]{1,4}$ && "$SECS" =~ ^[0-9]{1,3}$ ]] \
  || die "TOTAL and PARALLEL must be whole numbers up to 9999, SECONDS up to 999."
DIR="$(mktemp -d)"; trap 'rm -rf "$DIR"' EXIT

info "Opening $TOTAL streaming requests to $BASE/api/events, up to $PARALLEL at once, ${SECS}s each"
START=$(date +%s)
# One output file per stream; the HTTP status of each request goes to codes.txt.
# curl exits 28 when --max-time ends a stream, which is how these streams are meant to end.
curl -sN --parallel --parallel-immediate --parallel-max "$PARALLEL" --max-time "$SECS" \
  -o "$DIR/stream-#1.txt" -w '%{stderr}%{http_code}\n' "$BASE/api/events?[1-$TOTAL]" 2>"$DIR/codes.txt" || true
ELAPSED=$(( $(date +%s) - START ))

node - "$DIR" "$TOTAL" "$ELAPSED" <<'JS'
const fs = require("fs");
const [dir, total, elapsed] = process.argv.slice(2);
const codes = fs.readFileSync(`${dir}/codes.txt`, "utf8").split("\n").filter((l) => /^\d{3}$/.test(l));
const count = (c) => codes.filter((x) => x === c).length;
const envs = new Map();
let withData = 0;
for (const f of fs.readdirSync(dir).filter((n) => n.startsWith("stream-"))) {
  const events = fs.readFileSync(`${dir}/${f}`, "utf8").split("\n").filter((l) => l.startsWith("data: "));
  if (!events.length) continue;
  withData++;
  for (const line of events) {
    let s; try { s = JSON.parse(line.slice(6)); } catch { continue; }
    const e = envs.get(s.environmentId) || { streams: new Set(), peak: 0, cpuMs: 0, where: s.where };
    e.streams.add(f); e.peak = Math.max(e.peak, s.peakStreams, s.openStreams); e.cpuMs = Math.max(e.cpuMs, s.cpuMs);
    envs.set(s.environmentId, e);
  }
}
const list = [...envs.entries()].sort((a, b) => b[1].streams.size - a[1].streams.size);
const totalCpu = list.reduce((a, [, e]) => a + e.cpuMs, 0);
console.log("");
console.log(`Requests sent:        ${total} in ${elapsed}s`);
console.log(`Streams opened (200): ${count("200")}`);
if (count("429")) console.log(`Throttled (429):      ${count("429")}  (endpoint rate limit or environment cap reached)`);
const other = codes.length - count("200") - count("429");
if (other) console.log(`Other responses:      ${other}`);
console.log(`Streams that received events: ${withData}`);
console.log("");
console.log(`Execution environments that held them: ${list.length}`);
for (const [id, e] of list.slice(0, 12)) {
  console.log(`  environment ${id}  held ${String(e.streams.size).padStart(3)} of these streams  peak ${String(e.peak).padStart(3)} open at once  CPU ${e.cpuMs} ms  (${e.where})`);
}
if (list.length > 12) console.log(`  ... and ${list.length - 12} more`);
if (list.length) console.log(`\nCPU used by those environments in total: ${(totalCpu / 1000).toFixed(2)} s`);
JS
