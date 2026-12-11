// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: MIT-0
import test from "node:test";
import assert from "node:assert/strict";
import { bucketLocation, checkEndpoint, formatMs, makeName, newRunId } from "./helpers.js";

test("makeName builds lowercase, prefixed, S3-safe names", () => {
  assert.equal(makeName("R167 Demo", "Bucket", "2412071530ab12"), "r167-demo-bucket-2412071530ab12");
  assert.ok(makeName("r167-demo", "table", "x").length <= 63);
});

test("newRunId is stable for a given clock and random source", () => {
  const id = newRunId(new Date("2026-12-07T15:30:00Z"), () => 0.5);
  assert.match(id, /^2612071530[0-9a-z]{4}$/);
});

test("emulator mode requires a loopback endpoint and no real keys", () => {
  assert.match(checkEndpoint("emulator", {})!, /not set/);
  assert.match(checkEndpoint("emulator", { AWS_ENDPOINT_URL: "https://s3.amazonaws.com" })!, /not a local Emulator/);
  assert.match(checkEndpoint("emulator", { AWS_ENDPOINT_URL: "https://127.0.0.1:9297", AWS_ACCESS_KEY_ID: "AKIA" })!, /AWS_ACCESS_KEY_ID/);
  assert.equal(checkEndpoint("emulator", { AWS_ENDPOINT_URL: "https://127.0.0.1:9297" }), null);
});

test("real mode refuses a leftover endpoint override", () => {
  assert.match(checkEndpoint("real", { AWS_ENDPOINT_URL: "https://127.0.0.1:9297" })!, /Unset it/);
  assert.equal(checkEndpoint("real", {}), null);
});

test("real mode refuses a service-specific endpoint override", () => {
  assert.match(checkEndpoint("real", { AWS_ENDPOINT_URL_S3: "https://127.0.0.1:9297" })!, /AWS_ENDPOINT_URL_S3/);
  assert.match(checkEndpoint("real", { AWS_ENDPOINT_URL_SQS: "https://example.com" })!, /AWS_ENDPOINT_URL_SQS/);
  assert.equal(checkEndpoint("real", { AWS_ENDPOINT_URL_S3: "" }), null);
});

test("emulator mode refuses real credential sources and remote service overrides", () => {
  const base = { AWS_ENDPOINT_URL: "https://127.0.0.1:9297" };
  for (const k of [
    "AWS_SESSION_TOKEN", "AWS_PROFILE", "AWS_DEFAULT_PROFILE",
    "AWS_CONTAINER_CREDENTIALS_RELATIVE_URI", "AWS_CONTAINER_CREDENTIALS_FULL_URI", "AWS_WEB_IDENTITY_TOKEN_FILE",
  ]) {
    assert.match(checkEndpoint("emulator", { ...base, [k]: "x" })!, new RegExp(k));
  }
  assert.match(checkEndpoint("emulator", { ...base, AWS_ENDPOINT_URL_S3: "https://s3.amazonaws.com" })!, /AWS_ENDPOINT_URL_S3/);
  assert.equal(checkEndpoint("emulator", { ...base, AWS_ENDPOINT_URL_S3: "https://127.0.0.1:9297" }), null);
});

test("bucketLocation only applies outside us-east-1", () => {
  assert.equal(bucketLocation("us-east-1"), undefined);
  assert.deepEqual(bucketLocation("eu-west-1"), { LocationConstraint: "eu-west-1" });
});

test("formatMs", () => {
  assert.equal(formatMs(12.4), "12 ms");
  assert.equal(formatMs(1500), "1.5 s");
});
