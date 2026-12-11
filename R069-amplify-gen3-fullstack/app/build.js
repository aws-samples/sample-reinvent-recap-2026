// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: MIT-0
// Static build: copies index.html to dist/ and writes dist/config.json from the build environment.
// UNVERIFIED on a cloud build (not run): it assumes the build sees AMPLIFY_BACKEND_URL and
// AMPLIFY_BACKEND_PUBLISHABLE_KEY, the names `local run` gives the dev server. Check them in the docs.
const fs = require('fs');
const path = require('path');
const out = path.join(__dirname, '..', 'dist');
fs.mkdirSync(out, { recursive: true });
fs.copyFileSync(path.join(__dirname, 'index.html'), path.join(out, 'index.html'));
fs.writeFileSync(path.join(out, 'config.json'), JSON.stringify({
  url: process.env.AMPLIFY_BACKEND_URL || '',
  key: process.env.AMPLIFY_BACKEND_PUBLISHABLE_KEY || '',
}));
console.log('built dist/index.html and dist/config.json');
