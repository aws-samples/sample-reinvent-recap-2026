// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: MIT-0
// The dashboard page, kept in a module so the app needs no file system access
// (the AWS Emulator runs Web Function code without fs).
export default `<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>Lambda Web Functions demo</title>
<style>
  :root { --bg:#0f1b2a; --panel:#16263a; --text:#eef3f8; --muted:#9fb3c8; --accent:#ff9900; --good:#3ecf8e; }
  * { box-sizing: border-box; }
  body { margin:0; font:16px/1.4 system-ui, -apple-system, "Segoe UI", sans-serif; background:var(--bg); color:var(--text); }
  header { padding:24px 32px 8px; }
  h1 { margin:0; font-size:28px; }
  header p { margin:6px 0 0; color:var(--muted); }
  main { display:grid; grid-template-columns:repeat(auto-fit,minmax(220px,1fr)); gap:16px; padding:16px 32px; }
  .card { background:var(--panel); border-radius:14px; padding:18px 20px; }
  .label { color:var(--muted); font-size:13px; text-transform:uppercase; letter-spacing:.06em; }
  .value { font-size:40px; font-weight:700; margin-top:6px; font-variant-numeric:tabular-nums; }
  .small { font-size:18px; font-weight:600; }
  .wide { grid-column:1/-1; }
  canvas { width:100%; height:160px; display:block; }
  button { background:var(--accent); color:#111; border:2px solid #fff; border-radius:999px; padding:10px 22px; font-weight:700; font-size:16px; cursor:pointer; }
  button:disabled { opacity:.6; cursor:progress; }
  #status { color:var(--muted); margin-left:12px; }
  .dot { display:inline-block; width:10px; height:10px; border-radius:50%; background:var(--good); margin-right:8px; }
</style>
</head>
<body>
<header>
  <h1>Lambda Web Functions: one environment, many requests</h1>
  <p><span class="dot"></span><span id="where">connecting...</span> &middot; environment <b id="env">-</b> &middot; <span id="runtime"></span></p>
</header>
<main>
  <div class="card"><div class="label">Open streams (this environment)</div><div class="value" id="open">0</div></div>
  <div class="card"><div class="label">Peak open streams</div><div class="value" id="peak">0</div></div>
  <div class="card"><div class="label">Requests served</div><div class="value" id="reqs">0</div></div>
  <div class="card"><div class="label">CPU used</div><div class="value" id="cpu">0 ms</div></div>
  <div class="card"><div class="label">Environment alive for</div><div class="value small" id="uptime">0 s</div></div>
  <div class="card wide">
    <div class="label">CPU time used by this environment (ms)</div>
    <canvas id="chart" width="1200" height="160"></canvas>
    <p><button id="burn">Generate CPU load (about 1.5 s)</button><span id="status"></span></p>
  </div>
</main>
<script>
  const $ = (id) => document.getElementById(id);
  const points = [];
  function draw() {
    const c = $("chart"), g = c.getContext("2d");
    g.clearRect(0, 0, c.width, c.height);
    if (points.length < 2) return;
    const max = Math.max(...points, 100);
    g.strokeStyle = "#ff9900"; g.lineWidth = 3; g.beginPath();
    points.forEach((v, i) => {
      const x = (i / 59) * c.width, y = c.height - 8 - (v / max) * (c.height - 16);
      i ? g.lineTo(x, y) : g.moveTo(x, y);
    });
    g.stroke();
  }
  let lastCpu = null;
  function show(s) {
    $("where").textContent = "Served from " + s.where;
    $("env").textContent = s.environmentId;
    $("runtime").textContent = s.runtime;
    $("open").textContent = s.openStreams;
    $("peak").textContent = s.peakStreams;
    $("reqs").textContent = s.totalRequests;
    $("cpu").textContent = s.cpuMs.toLocaleString() + " ms";
    $("uptime").textContent = s.uptimeSeconds + " s";
    if (lastCpu !== null) { points.push(Math.max(0, s.cpuMs - lastCpu)); if (points.length > 60) points.shift(); draw(); }
    lastCpu = s.cpuMs;
  }
  // Live updates over server-sent events. Where streaming is not available (for example the
  // AWS Emulator runs each request to completion), fall back to polling /api/stats.
  let polling = null;
  function poll() { fetch("api/stats").then((r) => r.json()).then(show).catch(() => {}); }
  function startPolling() { if (!polling) { poll(); polling = setInterval(poll, 2000); } }
  let gotEvent = false;
  const es = new EventSource("api/events");
  es.onmessage = (e) => { gotEvent = true; show(JSON.parse(e.data)); };
  es.onerror = () => { if (!gotEvent) { es.close(); startPolling(); } else { $("where").textContent = "reconnecting..."; } };
  setTimeout(() => { if (!gotEvent) { es.close(); startPolling(); } }, 4000);
  // The CPU button needs the demo token. deploy.sh prints a dashboard URL that ends in #token=...;
  // a URL fragment stays in the browser and is never sent to the server or written to its logs.
  const token = new URLSearchParams(location.hash.slice(1)).get("token") || "";
  // Drop the token from the address bar and history once it is read.
  if (token) history.replaceState(null, "", location.pathname + location.search);
  $("burn").onclick = async () => {
    $("burn").disabled = true; $("status").textContent = "burning CPU...";
    try {
      // On your machine there is no token: the server accepts the fixed value "local" there only.
      const res = await fetch("api/cpu", { method: "POST", headers: { "x-r166-token": token || "local" } });
      if (res.status === 403) {
        $("status").textContent = "needs the demo token: open the dashboard URL that deploy.sh printed (it ends in #token=...)";
      } else {
        const r = await res.json();
        $("status").textContent = "done: " + r.burnedMs + " ms of work on environment " + r.environmentId;
      }
    } catch (e) { $("status").textContent = "failed: " + e.message; }
    $("burn").disabled = false;
  };
</script>
</body>
</html>
`;
