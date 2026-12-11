// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: MIT-0
// The same code runs against AWS Emulator and against real AWS. Only the environment changes.
//
//   node dist/smoke.js --mode emulator     (needs AWS_ENDPOINT_URL etc. from emulator-env.sh)
//   node dist/smoke.js --mode real         (uses your normal credential chain)
import { STSClient, GetCallerIdentityCommand } from "@aws-sdk/client-sts";
import {
  S3Client, CreateBucketCommand, PutObjectCommand, GetObjectCommand, ListObjectsV2Command,
  DeleteObjectCommand, DeleteBucketCommand, type CreateBucketConfiguration,
} from "@aws-sdk/client-s3";
import {
  DynamoDBClient, CreateTableCommand, DescribeTableCommand, PutItemCommand, GetItemCommand, DeleteTableCommand,
} from "@aws-sdk/client-dynamodb";
import {
  SQSClient, CreateQueueCommand, SendMessageCommand, ReceiveMessageCommand, DeleteMessageCommand, DeleteQueueCommand,
} from "@aws-sdk/client-sqs";
import { writeFileSync } from "node:fs";
import { bucketLocation, checkEndpoint, formatMs, makeName, newRunId, type Mode } from "./helpers.js";

const EMULATOR_ACCOUNT = "000000000000";

function arg(name: string, def: string): string {
  const i = process.argv.indexOf(`--${name}`);
  return i >= 0 && process.argv[i + 1] ? process.argv[i + 1] : def;
}

const mode = arg("mode", "emulator") as Mode;
const prefix = arg("prefix", "r167-demo");
const resultsFile = arg("results", "");
const region = process.env.AWS_REGION || process.env.AWS_DEFAULT_REGION || "us-east-1";

const problem = checkEndpoint(mode, process.env);
if (problem) {
  console.error(`ERROR ${problem}`);
  process.exit(2);
}

// In emulator mode the SDK picks up AWS_ENDPOINT_URL from the environment. The Emulator uses an IP
// address as its endpoint, so S3 must put the bucket name in the path, and host-prefix injection is off.
const emu = mode === "emulator";
const common = { region, ...(emu ? { disableHostPrefix: true } : {}) };
const sts = new STSClient(common);
const s3 = new S3Client({ ...common, ...(emu ? { forcePathStyle: true } : {}) });
const ddb = new DynamoDBClient(common);
const sqs = new SQSClient(common);

type Result = { name: string; ok: boolean; ms: number; detail: string };
const results: Result[] = [];
const cleanups: Array<{ label: string; fn: () => Promise<unknown> }> = [];

async function step(name: string, fn: () => Promise<string | void>): Promise<void> {
  const t0 = performance.now();
  try {
    const detail = (await fn()) ?? "";
    const ms = performance.now() - t0;
    results.push({ name, ok: true, ms, detail });
    console.log(`PASS  ${name.padEnd(34)} ${formatMs(ms).padStart(8)}  ${detail}`);
  } catch (err) {
    const ms = performance.now() - t0;
    const detail = err instanceof Error ? `${err.name}: ${err.message}` : String(err);
    results.push({ name, ok: false, ms, detail });
    console.log(`FAIL  ${name.padEnd(34)} ${formatMs(ms).padStart(8)}  ${detail}`);
  }
}

function must<T>(v: T | undefined | null, what: string): T {
  if (v === undefined || v === null) throw new Error(`expected ${what} in the response`);
  return v;
}

async function main(): Promise<void> {
  const runId = newRunId();
  const bucket = makeName(prefix, "bucket", runId);
  const table = makeName(prefix, "table", runId);
  const queue = makeName(prefix, "queue", runId);
  let queueUrl = "";
  console.log(`Mode: ${mode}   Region: ${region}   Run: ${runId}`);

  await step("sts: who am I", async () => {
    const id = await sts.send(new GetCallerIdentityCommand({}));
    if (emu && id.Account !== EMULATOR_ACCOUNT) {
      throw new Error(`expected the Emulator account ${EMULATOR_ACCOUNT} but got ${id.Account}. Requests may not be reaching the Emulator.`);
    }
    return `account ${id.Account}`;
  });
  if (results[0]?.ok === false) return finish();

  await step("s3: create bucket", async () => {
    await s3.send(new CreateBucketCommand({ Bucket: bucket, CreateBucketConfiguration: bucketLocation(region) as CreateBucketConfiguration | undefined }));
    cleanups.unshift({ label: `s3 bucket ${bucket}`, fn: () => s3.send(new DeleteBucketCommand({ Bucket: bucket })) });
    return bucket;
  });
  await step("s3: put and get object", async () => {
    const body = `hello from run ${runId}`;
    await s3.send(new PutObjectCommand({ Bucket: bucket, Key: "hello.txt", Body: body }));
    cleanups.unshift({ label: "s3 object hello.txt", fn: () => s3.send(new DeleteObjectCommand({ Bucket: bucket, Key: "hello.txt" })) });
    const got = await s3.send(new GetObjectCommand({ Bucket: bucket, Key: "hello.txt" }));
    const text = await must(got.Body, "an object body").transformToString();
    if (text !== body) throw new Error(`object content differs: '${text}'`);
    return `read back "${text}"`;
  });
  await step("s3: list objects", async () => {
    const out = await s3.send(new ListObjectsV2Command({ Bucket: bucket }));
    const keys = (out.Contents ?? []).map((o) => o.Key);
    if (!keys.includes("hello.txt")) throw new Error(`hello.txt missing from ${JSON.stringify(keys)}`);
    return `${keys.length} object`;
  });

  await step("dynamodb: create table", async () => {
    await ddb.send(new CreateTableCommand({
      TableName: table,
      AttributeDefinitions: [{ AttributeName: "pk", AttributeType: "S" }],
      KeySchema: [{ AttributeName: "pk", KeyType: "HASH" }],
      BillingMode: "PAY_PER_REQUEST",
    }));
    cleanups.unshift({ label: `dynamodb table ${table}`, fn: () => ddb.send(new DeleteTableCommand({ TableName: table })) });
    for (let i = 0; i < 60; i++) {
      const d = await ddb.send(new DescribeTableCommand({ TableName: table }));
      if (d.Table?.TableStatus === "ACTIVE") return `${table} ACTIVE`;
      await new Promise((r) => setTimeout(r, 500));
    }
    throw new Error("table did not become ACTIVE in 30 s");
  });
  await step("dynamodb: put and get item", async () => {
    await ddb.send(new PutItemCommand({ TableName: table, Item: { pk: { S: "demo" }, note: { S: "stored" } } }));
    const got = await ddb.send(new GetItemCommand({ TableName: table, Key: { pk: { S: "demo" } } }));
    const note = got.Item?.note?.S;
    if (note !== "stored") throw new Error(`unexpected item ${JSON.stringify(got.Item)}`);
    return `read back note="${note}"`;
  });

  await step("sqs: create queue", async () => {
    const q = await sqs.send(new CreateQueueCommand({ QueueName: queue }));
    const url = must(q.QueueUrl, "a queue URL");
    queueUrl = url;
    cleanups.unshift({ label: `sqs queue ${queue}`, fn: () => sqs.send(new DeleteQueueCommand({ QueueUrl: url })) });
    return queue;
  });
  await step("sqs: send, receive, delete", async () => {
    const url = queueUrl;
    await sqs.send(new SendMessageCommand({ QueueUrl: url, MessageBody: "ping" }));
    for (let i = 0; i < 5; i++) {
      const r = await sqs.send(new ReceiveMessageCommand({ QueueUrl: url, WaitTimeSeconds: 2, MaxNumberOfMessages: 1 }));
      const m = r.Messages?.[0];
      if (m) {
        await sqs.send(new DeleteMessageCommand({ QueueUrl: url, ReceiptHandle: must(m.ReceiptHandle, "a receipt handle") }));
        if (m.Body !== "ping") throw new Error(`unexpected body '${m.Body}'`);
        return `received "${m.Body}"`;
      }
    }
    throw new Error("no message received after 5 attempts");
  });

  await finish();
}

// Runs each cleanup once: splice empties the list, so an error path and a signal cannot both delete twice.
async function runCleanups(): Promise<void> {
  for (const c of cleanups.splice(0)) {
    try { await c.fn(); console.log(`      cleaned up ${c.label}`); }
    catch (err) { console.log(`WARN  could not clean up ${c.label}: ${err instanceof Error ? err.message : err}`); }
  }
}

async function finish(): Promise<void> {
  await runCleanups();
  const failed = results.filter((r) => !r.ok).length;
  const total = results.reduce((a, r) => a + r.ms, 0);
  console.log(`\n${results.length - failed}/${results.length} checks passed in ${formatMs(total)} (${mode} mode)`);
  if (resultsFile) writeFileSync(resultsFile, JSON.stringify({ mode, region, results }, null, 2));
  process.exit(failed ? 1 : 0);
}

// In --real-aws mode an interrupted run would leave a bucket, table or queue behind, so delete what was
// created before exiting on Ctrl+C, SIGTERM or an error outside step().
async function abort(code: number, why: string): Promise<never> {
  console.error(`ERROR ${why}. Cleaning up before exit.`);
  await runCleanups();
  process.exit(code);
}
process.once("SIGINT", () => void abort(130, "interrupted (SIGINT)"));
process.once("SIGTERM", () => void abort(143, "terminated (SIGTERM)"));

main().catch((err: unknown) => abort(1, err instanceof Error ? err.message : String(err)));
