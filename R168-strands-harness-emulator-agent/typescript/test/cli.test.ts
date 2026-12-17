// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: MIT-0
//
// The command line, run as a real process. Both refusals happen before any file, Docker or model
// is touched, so no Emulator is needed.

import assert from 'node:assert/strict'
import { spawnSync } from 'node:child_process'
import { dirname, join } from 'node:path'
import { test } from 'node:test'
import { fileURLToPath } from 'node:url'
import { modelProviderError } from '../src/agent.ts'

const agent = join(dirname(fileURLToPath(import.meta.url)), '..', 'src', 'agent.ts')
const run = (...args: string[]) =>
  spawnSync(process.execPath, ['--import', 'tsx', agent, ...args], { encoding: 'utf8', env: { ...process.env, AWS_ENDPOINT_URL: '' } })

test('cli: a bad run id exits 2', () => {
  for (const id of ['UPPER', 'has-dash', '', 'x'.repeat(33)]) {
    const r = run('--run-id', id)
    assert.equal(r.status, 2, id)
    assert.match(r.stderr, /^ERROR: --run-id must be 1 to 32 lowercase letters or digits\./)
  }
})

test('cli: a missing run id exits 2', () => {
  assert.equal(run().status, 2)
})

test('cli: a non-Bedrock model exits 2', () => {
  for (const model of ['openai/gpt-x', 'anthropic/claude-x']) {
    const r = run('--run-id', 'abc123', '--model', model)
    assert.equal(r.status, 2, model)
    assert.match(r.stderr, /^ERROR: --model must start with bedrock\//)
  }
})

test('cli: bedrock/ and bare ids are accepted by the model check', () => {
  assert.equal(modelProviderError('bedrock/global.anthropic.claude-sonnet-5-5'), undefined)
  assert.equal(modelProviderError('global.anthropic.claude-sonnet-5-5'), undefined)
  assert.notEqual(modelProviderError('openai/gpt-x'), undefined)
})
