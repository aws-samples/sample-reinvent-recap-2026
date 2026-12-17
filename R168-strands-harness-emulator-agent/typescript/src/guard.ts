// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: MIT-0
//
// The safety hook: a deterministic check that runs before every tool call, in code rather than in
// the prompt. It is a speed bump, not a boundary: a determined model can spell any of these
// another way. The wall is the container (container-shell.ts). The rules mirror agent.py and
// tests/contract.json, and the first match wins.

import { appendFileSync } from 'node:fs'

export interface GuardRule {
  readonly pattern: RegExp
  readonly reason: string
}

export const GUARD_RULES: readonly GuardRule[] = [
  { pattern: /--profile\b/, reason: 'uses an AWS profile (the shell must only use the Emulator)' },
  {
    pattern: /--endpoint-url[=\s]+(?!https?:\/\/(127\.0\.0\.1|localhost)[:/])\S+/,
    reason: 'points the AWS CLI at a non-local endpoint',
  },
  {
    pattern: /\b(unset|export|env|declare|typeset|readonly)\b[^;&|\n]*\bAWS_\w+/,
    reason: 'changes the Emulator settings',
  },
  {
    pattern: /(?:^|[\s;&|(])AWS_\w+=/,
    reason: 'sets an AWS variable (the Emulator settings are fixed)',
  },
  // The lookbehind keeps hostnames such as docs.aws.amazon.com out of this rule.
  {
    pattern: /(?<![A-Za-z0-9-])\.aws\b/,
    reason: 'reads or writes a .aws folder (your real credentials live there)',
  },
  // Catches spellings such as ~/.a""ws/credentials or /Users/*/.a?s/credentials.
  {
    pattern: /(?<![A-Za-z0-9_])credentials\b/,
    reason: 'reads a credentials file (your real credentials live in one)',
  },
  {
    pattern: /169\.254\.169\.254|169\.254\.170\.2|fd00:ec2::254/,
    reason: 'calls the instance metadata service (it holds real credentials on EC2)',
  },
  {
    pattern: /environ\b|(?:^|[\s;&|(/])ps(?:\s|$)|\b(pgrep|lsof|sysctl)\b/,
    reason: "reads another process's environment (the parent holds your real sign-in)",
  },
  {
    pattern: /\brm\s+(-[a-zA-Z]*r|--recursive)|\bfind\b[^;&|\n]*\s-delete\b|\brmtree\b/,
    reason: 'deletes files recursively',
  },
]

/** The reason of the first rule that matches `text`, or undefined when the call is allowed. */
export function blockReason(text: string): string | undefined {
  return GUARD_RULES.find((rule) => rule.pattern.test(text))?.reason
}

/** What the model is told when a call is cancelled. */
export function cancelMessage(reason: string): string {
  return `Blocked by the demo's safety hook: this command ${reason}. Use the AWS CLI as configured, in the current directory.`
}

/** The text a call is judged on: `command`, then `code`, then `path` (file tools carry a path). */
export function toolText(input: unknown): string {
  if (typeof input !== 'object' || input === null) return ''
  const fields = input as Record<string, unknown>
  for (const key of ['command', 'code', 'path']) {
    const value = fields[key]
    if (value !== undefined && value !== null && value !== '' && value !== false) {
      return typeof value === 'string' ? value : String(value)
    }
  }
  return ''
}

const clip = (line: string): string => Array.from(line).slice(0, 160).join('')

/** The lines printed for a tool call: the first line, up to 5 more indented, then a count. */
export function describeCall(name: string, text: string): string[] {
  const trimmed = text.trim()
  const shown = trimmed === '' ? [] : trimmed.split(/\r\n|\r|\n/)
  const out = [`\n  [${name}] ${shown[0] === undefined ? '' : clip(shown[0])}`]
  for (const line of shown.slice(1, 6)) out.push(`          ${clip(line)}`)
  if (shown.length > 6) out.push(`          ... (${shown.length - 6} more lines)`)
  return out
}

/** The slice of the SDK's BeforeToolCallEvent that the guard uses. */
export interface GuardEvent {
  readonly toolUse: { readonly name: string; readonly input: unknown }
  cancel: boolean | string
}

export interface GuardOptions {
  /** Where lines go. Defaults to stdout. */
  readonly print?: (line: string) => void
  /** The file every tool call is written to in full (tool-calls.log). */
  readonly logFile?: string
}

/** Print what the agent is about to run, and cancel the call if it breaks a rule. */
export function makeGuardHook(options: GuardOptions = {}): (event: GuardEvent) => void {
  const print = options.print ?? ((line: string) => console.log(line))
  return (event) => {
    const { name, input } = event.toolUse
    const text = toolText(input)
    if (options.logFile !== undefined) {
      const stamp = new Date().toTimeString().slice(0, 8)
      appendFileSync(options.logFile, `### ${stamp} ${name}\n${JSON.stringify(input ?? {}, null, 2)}\n\n`)
    }
    for (const line of describeCall(name, text)) print(line)
    const reason = blockReason(text)
    if (reason !== undefined) {
      event.cancel = cancelMessage(reason)
      print(`  BLOCKED by hook: ${reason}`)
    }
  }
}
