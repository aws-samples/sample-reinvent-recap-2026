// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: MIT-0
// A plain Node.js HTTP server with no dependencies and no Lambda-specific code.
// The same file runs on your laptop (`npm start`), on AWS Emulator, and as an AWS Lambda Web Function.
//
// The only thing Lambda provides is AWS_LAMBDA_HTTP_ENDPOINT, the host:port to listen on.
// Locally we fall back to 127.0.0.1:3000.
//
// It uses only the core modules the AWS Emulator's Web Functions runtime also provides (http and
// friends; no fs or crypto), so the unchanged code answers on the Emulator's endpoint too.
//
// Routes
//   GET /             live dashboard (HTML)
//   GET /api/events   server-sent events: this environment's stats every 2 s, connection stays open
//   GET /api/stats    the same stats as JSON, once
//   POST /api/cpu     burns about 1.5 s of CPU so you can see active-CPU billing on the chart.
//                     Needs the demo token (header x-r166-token) on Lambda; "x-r166-token: local" on your machine
//   GET /healthz      "ok"
//
// Auth: the read-only routes are public and show only counters. The one route that spends CPU,
// POST /api/cpu, answers 403 unless the request carries the token deploy.sh generated for this
// deployment (R166_CPU_TOKEN). With no token configured it is disabled, except in local mode,
// where it needs the fixed header "x-r166-token: local".
import http from "node:http";
import page from "./page.js";

const [host, portText] = (process.env.AWS_LAMBDA_HTTP_ENDPOINT || "127.0.0.1:3000").split(":");
const port = Number(portText);
// Only used for the label on the dashboard. `npm start` and run.sh set R166_LOCAL=1 on your machine.
const onLambda = process.env.R166_LOCAL !== "1";

// Each execution environment is one long-lived process, so these counters describe one environment.
const environmentId = Math.random().toString(16).slice(2, 8).padEnd(6, "0");
const startedAt = Date.now();
let openStreams = 0;
let peakStreams = 0;
let totalRequests = 0;
let busyMs = 0; // fallback CPU estimate where process.cpuUsage is not available
const streams = new Set();

function cpuMs() {
  if (typeof process.cpuUsage === "function") {
    const c = process.cpuUsage();
    return Math.round((c.user + c.system) / 1000);
  }
  return Math.round(busyMs);
}

export function stats() {
  return {
    environmentId,
    where: onLambda ? (process.env.AWS_REGION ? `Lambda Web Function in ${process.env.AWS_REGION}` : "Lambda Web Function") : "your machine",
    runtime: process.versions && process.versions.node ? `Node.js ${process.versions.node} on ${process.arch}` : "JavaScript runtime",
    uptimeSeconds: Math.round((Date.now() - startedAt) / 1000),
    openStreams,
    peakStreams,
    totalRequests,
    cpuMs: cpuMs(),
    at: new Date().toISOString(),
  };
}

// Pure JavaScript busy work (no crypto module needed): about `ms` milliseconds of CPU.
function burnCpu(ms) {
  const t0 = Date.now();
  let x = 0;
  let rounds = 0;
  while (Date.now() - t0 < ms) {
    for (let i = 0; i < 100_000; i++) x = (x * 1_103_515_245 + 12_345 + i) % 2_147_483_648;
    rounds++;
  }
  busyMs += Date.now() - t0;
  return { rounds, x };
}

// Compare without stopping at the first different character. node:crypto is not available on the
// AWS Emulator, so this is plain JavaScript.
function sameToken(given, expected) {
  if (typeof given !== "string" || given.length !== expected.length) return false;
  let diff = 0;
  for (let i = 0; i < expected.length; i++) diff |= given.charCodeAt(i) ^ expected.charCodeAt(i);
  return diff === 0;
}

// Read the environment on each call so the rule is easy to test.
// Local mode has no token, so it asks for the fixed header "x-r166-token: local". A web page in your
// browser cannot add a custom header to a cross-site request without a CORS preflight, which this
// server never answers, so other sites cannot burn your CPU. Keep local mode on 127.0.0.1.
function mayBurnCpu(req) {
  const expected = process.env.R166_CPU_TOKEN || "";
  if (expected === "") return process.env.R166_LOCAL === "1" && req.headers["x-r166-token"] === "local";
  return sameToken(req.headers["x-r166-token"], expected);
}

// nosniff and DENY on every response: the dashboard has a button, so it must not be framed by another site.
const SECURITY_HEADERS = { "x-content-type-options": "nosniff", "x-frame-options": "DENY" };

function send(res, status, type, body) {
  res.writeHead(status, { "content-type": type, "cache-control": "no-store", ...SECURITY_HEADERS });
  res.end(body);
}

function route(req, res) {
  totalRequests++;
  let url;
  try {
    url = new URL(req.url || "/", "http://localhost");
  } catch (err) {
    // A request target such as "//[" is not a valid URL; answer 400 instead of throwing.
    return send(res, 400, "application/json", JSON.stringify({ error: "bad request" }));
  }

  if (req.method === "GET" && url.pathname === "/") return send(res, 200, "text/html; charset=utf-8", page);
  if (req.method === "GET" && url.pathname === "/healthz") return send(res, 200, "text/plain", "ok");
  if (req.method === "GET" && url.pathname === "/api/stats") return send(res, 200, "application/json", JSON.stringify(stats()));

  if (req.method === "POST" && url.pathname === "/api/cpu") {
    if (!mayBurnCpu(req)) return send(res, 403, "application/json", JSON.stringify({ error: "forbidden" }));
    const t0 = Date.now();
    const { rounds } = burnCpu(1500);
    return send(res, 200, "application/json", JSON.stringify({ burnedMs: Date.now() - t0, rounds, ...stats() }));
  }

  if (req.method === "GET" && url.pathname === "/api/events") {
    res.writeHead(200, { "content-type": "text/event-stream", "cache-control": "no-store", connection: "keep-alive", ...SECURITY_HEADERS });
    openStreams++;
    peakStreams = Math.max(peakStreams, openStreams);
    streams.add(res);
    res.write(`data: ${JSON.stringify(stats())}\n\n`);
    req.on("close", () => { openStreams--; streams.delete(res); });
    return;
  }

  send(res, 404, "application/json", JSON.stringify({ error: "not found" }));
}

// One bad request must never take down the process: it would drop every stream this environment holds.
export const server = http.createServer((req, res) => {
  try {
    route(req, res);
  } catch (err) {
    if (!res.headersSent) send(res, 500, "application/json", JSON.stringify({ error: "internal error" }));
    else res.end();
  }
});

// One timer pushes to every open stream, so a few hundred streams cost almost no CPU.
const ticker = setInterval(() => {
  const line = `data: ${JSON.stringify(stats())}\n\n`;
  for (const res of streams) res.write(line);
}, 2000);
if (ticker && typeof ticker.unref === "function") ticker.unref();

// Many streams stay open for a long time; do not let Node's defaults close them early.
server.requestTimeout = 0;
server.headersTimeout = 65_000;
server.keepAliveTimeout = 65_000;
server.maxConnections = 1000;

if (process.env.NODE_TEST !== "1") {
  server.listen(port, host, () => {
    console.log(`listening on http://${host}:${port}  environment ${environmentId}`);
  });
}
