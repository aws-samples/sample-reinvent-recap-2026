// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: MIT-0
//
// The hook with a scripted model: a cancelled call never reaches the sandbox, and the tools the
// harness adds on its own pass through the guard as well. No Docker, no model call.

import assert from 'node:assert/strict'
import { test } from 'node:test'
import { mkdtempSync, readFileSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { AfterToolCallEvent } from '@strands-agents/sdk'
import { buildAgent } from '../src/agent.ts'
import { cancelMessage } from '../src/guard.ts'
import { FakeSandbox, ScriptedModel, loadContract } from './helpers.ts'

test('hook: an AWS profile command is cancelled before the sandbox sees it', async () => {
  const sandbox = new FakeSandbox()
  const agent = await buildAgent(
    new ScriptedModel([
      { tool: 'shell', input: { command: 'aws s3 ls --profile default' } },
      { tool: 'shell', input: { command: 'aws s3 ls' } },
    ]),
    sandbox,
  )
  const results: string[] = []
  agent.addHook(AfterToolCallEvent, (ev) => {
    results.push(ev.result.content.map((c) => ('text' in c ? c.text : '')).join(''))
  })
  await agent.invoke('go')
  assert.equal(results[0], cancelMessage('uses an AWS profile (the shell must only use the Emulator)'))
  assert.equal(sandbox.commands.some((c) => c.includes('--profile')), false)
  assert.equal(sandbox.commands.some((c) => c.includes('aws s3 ls')), true, 'the allowed command did run')
})

test('hook: the guard sees a call to every harness-added tool', async () => {
  const added = loadContract().harnessAddedTypescript
  const inputs: Record<string, Record<string, unknown>> = {
    manage_background_task: { mode: 'list' },
    retrieve_context: { reference: 'x' },
  }
  const logFile = join(mkdtempSync(join(tmpdir(), 'r168-hook-')), 'tool-calls.log')
  const script = added.map((tool) => ({ tool, input: inputs[tool] ?? {} }))
  const agent = await buildAgent(new ScriptedModel(script), new FakeSandbox(), logFile)
  await agent.invoke('go')
  // The guard writes every call it sees to the log, so a name here means the hook ran for that tool.
  const logged = [...readFileSync(logFile, 'utf8').matchAll(/^### \S+ (\S+)$/gm)].map((m) => m[1])
  assert.deepEqual(logged, [...added])
})
