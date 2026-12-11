// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: MIT-0
// Dev server for the notes app. No dependencies.
// `aws amplifygen3 local run` starts it with AMPLIFY_BACKEND_URL and AMPLIFY_BACKEND_PUBLISHABLE_KEY set
// and trusts this server's origin for sign-in. /config.json hands both values to the page.
const http = require('http');
const fs = require('fs');
const path = require('path');

const port = Number(process.env.PORT || 3000);
const cfg = {
  url: process.env.AMPLIFY_BACKEND_URL || 'http://localhost:3001',
  key: process.env.AMPLIFY_BACKEND_PUBLISHABLE_KEY || 'hpk_v1.local',
};

const SECURITY_HEADERS = {
  'x-content-type-options': 'nosniff',
  'x-frame-options': 'DENY',
  'referrer-policy': 'no-referrer',
};

http.createServer((req, res) => {
  for (const [k, v] of Object.entries(SECURITY_HEADERS)) res.setHeader(k, v);
  const p = req.url.split('?')[0];
  if (p === '/config.json') {
    res.writeHead(200, { 'content-type': 'application/json' });
    return res.end(JSON.stringify(cfg));
  }
  if (p === '/' || p === '/index.html') {
    res.writeHead(200, { 'content-type': 'text/html; charset=utf-8' });
    return res.end(fs.readFileSync(path.join(__dirname, 'index.html')));
  }
  res.writeHead(404).end('not found');
}).listen(port, '127.0.0.1', () => console.log(`notes app on http://localhost:${port}`));
