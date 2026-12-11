// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: MIT-0
// Pure helpers, kept separate so they can be unit tested without any AWS calls.

export type Mode = "emulator" | "real";

/** Resource names are unique per run and carry a prefix, so teardown can find leftovers. */
export function makeName(prefix: string, kind: string, runId: string): string {
  const clean = (s: string) => s.toLowerCase().replace(/[^a-z0-9-]/g, "-").replace(/-+/g, "-");
  return `${clean(prefix)}-${clean(kind)}-${clean(runId)}`.replace(/^-|-$/g, "");
}

export function newRunId(now: Date = new Date(), rand: () => number = Math.random): string {
  const stamp = now.toISOString().replace(/[-:TZ.]/g, "").slice(2, 12); // yymmddHHMM
  const suffix = Math.floor(rand() * 36 ** 4).toString(36).padStart(4, "0");
  return `${stamp}${suffix}`;
}

/**
 * Safety guard. In emulator mode every request must go to a loopback endpoint, otherwise the SDK
 * could fall through to real AWS with real credentials. In real mode a leftover endpoint override
 * would send real calls to the Emulator, which is just as confusing, so refuse that too.
 */
export function checkEndpoint(mode: Mode, env: Record<string, string | undefined>): string | null {
  const ep = env.AWS_ENDPOINT_URL;
  // Service-specific overrides (AWS_ENDPOINT_URL_S3 and so on) win over AWS_ENDPOINT_URL in the SDK.
  const serviceOverrides = Object.keys(env).filter((k) => k.startsWith("AWS_ENDPOINT_URL_") && env[k]);
  const loopback = /^https:\/\/127\.0\.0\.1:\d+\/?$/;
  if (mode === "emulator") {
    if (!ep) return "AWS_ENDPOINT_URL is not set. Run through run.sh, or source _shared/emulator/emulator-env.sh first.";
    if (!loopback.test(ep)) return `AWS_ENDPOINT_URL is '${ep}', which is not a local Emulator endpoint (https://127.0.0.1:<port>). Refusing to continue.`;
    const remote = serviceOverrides.find((k) => !loopback.test(env[k] ?? ""));
    if (remote) return `${remote} is '${env[remote]}', which is not a local Emulator endpoint. Unset it.`;
    // Real credential sources the SDK could pick up instead of the Emulator keys.
    for (const k of [
      "AWS_ACCESS_KEY_ID", "AWS_SESSION_TOKEN", "AWS_PROFILE", "AWS_DEFAULT_PROFILE",
      "AWS_CONTAINER_CREDENTIALS_RELATIVE_URI", "AWS_CONTAINER_CREDENTIALS_FULL_URI", "AWS_WEB_IDENTITY_TOKEN_FILE",
    ]) {
      if (env[k]) return `${k} is set. Unset it so requests are signed with the Emulator keys.`;
    }
    return null;
  }
  if (ep) return `AWS_ENDPOINT_URL is set to '${ep}', so calls would not reach AWS. Unset it to use --real-aws.`;
  if (serviceOverrides.length) return `${serviceOverrides.join(", ")} is set, so some calls would not reach AWS. Unset it to use --real-aws.`;
  return null;
}

/** S3 needs a LocationConstraint for every Region except us-east-1. */
export function bucketLocation(region: string): { LocationConstraint: string } | undefined {
  return region === "us-east-1" ? undefined : { LocationConstraint: region };
}

export function formatMs(ms: number): string {
  return ms < 1000 ? `${Math.round(ms)} ms` : `${(ms / 1000).toFixed(1)} s`;
}
