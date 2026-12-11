// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: MIT-0
import test from "node:test";
import assert from "node:assert/strict";
import net from "node:net";
import { server, stats } from "../app/index.js";

async function withServer(fn) {
  await new Promise((r) => server.listen(0, "127.0.0.1", r));
  const { port } = server.address();
  try { await fn(`http://127.0.0.1:${port}`); } finally { await new Promise((r) => server.close(r)); }
}

test("serves the dashboard, health and stats", async () => {
  await withServer(async (base) => {
    const page = await fetch(`${base}/`);
    assert.equal(page.status, 200);
    assert.match(await page.text(), /Lambda Web Functions/);
    assert.equal(await (await fetch(`${base}/healthz`)).text(), "ok");
    const s = await (await fetch(`${base}/api/stats`)).json();
    assert.equal(typeof s.environmentId, "string");
    assert.equal(s.where, "your machine"); // no AWS_LAMBDA_HTTP_ENDPOINT in the test environment
    assert.equal((await fetch(`${base}/nope`)).status, 404);
  });
});

test("counts many concurrent open streams in one process", async () => {
  await withServer(async (base) => {
    const controllers = [];
    const opened = [];
    for (let i = 0; i < 50; i++) {
      const c = new AbortController();
      controllers.push(c);
      opened.push(fetch(`${base}/api/events`, { signal: c.signal }).then(async (r) => {
        const reader = r.body.getReader();
        await reader.read(); // first event arrives straight away
        return reader;
      }));
    }
    await Promise.all(opened);
    const s = await (await fetch(`${base}/api/stats`)).json();
    assert.equal(s.openStreams, 50);
    assert.ok(s.peakStreams >= 50);
    controllers.forEach((c) => c.abort());
  });
});

test("CPU endpoint burns roughly 1.5 s and reports it", async () => {
  await withServer(async (base) => {
    const before = stats().cpuMs;
    const r = await (await fetch(`${base}/api/cpu`, { method: "POST", headers: { "x-r166-token": "local" } })).json();
    assert.ok(r.burnedMs >= 1400, `burned ${r.burnedMs} ms`);
    assert.ok(r.cpuMs - before >= 1000, "CPU time should rise by about a second or more");
  });
});

test("local mode refuses a CPU request without the local header", async () => {
  await withServer(async (base) => {
    const before = stats().cpuMs;
    assert.equal((await fetch(`${base}/api/cpu`, { method: "POST" })).status, 403, "no header");
    assert.equal((await fetch(`${base}/api/cpu`, { method: "POST", headers: { "x-r166-token": "other" } })).status, 403, "wrong header");
    assert.ok(stats().cpuMs - before < 500, "a refused request must not burn CPU");
  });
});

test("every response sends nosniff and frame-deny headers", async () => {
  await withServer(async (base) => {
    for (const path of ["/", "/healthz", "/api/stats", "/nope"]) {
      const r = await fetch(`${base}${path}`);
      assert.equal(r.headers.get("x-content-type-options"), "nosniff", path);
      assert.equal(r.headers.get("x-frame-options"), "DENY", path);
    }
  });
});

// Run fn with temporary environment settings, then restore them.
async function withEnv(vars, fn) {
  const saved = Object.fromEntries(Object.keys(vars).map((k) => [k, process.env[k]]));
  for (const [k, v] of Object.entries(vars)) { if (v === undefined) delete process.env[k]; else process.env[k] = v; }
  try { await fn(); } finally {
    for (const [k, v] of Object.entries(saved)) { if (v === undefined) delete process.env[k]; else process.env[k] = v; }
  }
}

test("CPU endpoint is closed on Lambda when no token is configured", async () => {
  await withEnv({ R166_LOCAL: undefined, R166_CPU_TOKEN: undefined }, async () => {
    await withServer(async (base) => {
      const before = stats().cpuMs;
      const r = await fetch(`${base}/api/cpu`, { method: "POST" });
      assert.equal(r.status, 403);
      assert.ok(stats().cpuMs - before < 500, "a refused request must not burn CPU");
    });
  });
});

test("CPU endpoint needs the exact token when one is configured", async () => {
  await withEnv({ R166_LOCAL: undefined, R166_CPU_TOKEN: "s3cr3t-demo-token" }, async () => {
    await withServer(async (base) => {
      const post = (headers) => fetch(`${base}/api/cpu`, { method: "POST", headers });
      assert.equal((await post({})).status, 403, "no header");
      assert.equal((await post({ "x-r166-token": "wrong" })).status, 403, "wrong token");
      assert.equal((await post({ "x-r166-token": "s3cr3t-demo-token-longer" })).status, 403, "longer token");
      assert.equal((await fetch(`${base}/api/cpu`, { method: "GET", headers: { "x-r166-token": "s3cr3t-demo-token" } })).status, 404, "wrong method");
      const ok = await post({ "x-r166-token": "s3cr3t-demo-token" });
      assert.equal(ok.status, 200);
      assert.ok((await ok.json()).burnedMs >= 1400);
    });
  });
});

test("a malformed request target gets 400 and the server keeps serving", async () => {
  await withServer(async (base) => {
    const { port } = server.address();
    for (const target of ["//[", "//%", "http://[::1"]) {
      const status = await new Promise((resolve, reject) => {
        const s = net.connect(port, "127.0.0.1", () => s.write(`GET ${target} HTTP/1.1\r\nHost: x\r\nConnection: close\r\n\r\n`));
        let data = "";
        s.on("data", (d) => { data += d; });
        s.on("end", () => resolve(data.split(" ")[1]));
        s.on("error", reject);
      });
      assert.ok(["400", "404"].includes(status), `target ${target} got ${status}`);
    }
    assert.equal(await (await fetch(`${base}/healthz`)).text(), "ok");
  });
});
