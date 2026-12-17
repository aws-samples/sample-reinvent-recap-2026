// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: MIT-0
//
// Contract tests: everything here is read from tests/contract.json, the file all three R168
// agents share. Change a value there and this suite goes red until the TypeScript agent agrees.

import assert from 'node:assert/strict'
import { chmodSync, mkdirSync, mkdtempSync, readFileSync, realpathSync, statSync, writeFileSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { test } from 'node:test'
import { BUILTIN_TOOLS, buildAgent } from '../src/agent.ts'
import {
  ContainerShell,
  DEFAULT_SHELL_IMAGE,
  MAX_SHELL_SECONDS,
  capTimeout,
  copyEmulatorFiles,
  currentIds,
  dockerRunArgs,
} from '../src/container-shell.ts'
import { GUARD_RULES, blockReason, cancelMessage, toolText } from '../src/guard.ts'
import { FakeSandbox, ScriptedModel, fill, loadContract } from './helpers.ts'

const contract = loadContract()
const work = realpathSync(mkdtempSync(join(tmpdir(), 'r168-ts-')))
const ids = currentIds()

test('guard: the nine reasons, in rule order', () => {
  assert.deepEqual(
    GUARD_RULES.map((r) => r.reason),
    contract.reasons,
  )
})

test('guard: every blocked command is blocked, every allowed one passes', () => {
  assert.equal(contract.block.length, 24)
  assert.equal(contract.allow.length, 6)
  for (const command of contract.block) {
    assert.notEqual(blockReason(command), undefined, `should block: ${command}`)
  }
  for (const command of contract.allow) {
    assert.equal(blockReason(command), undefined, `should allow: ${command}`)
  }
})

test('guard: file tools carry a path, and the path is judged', () => {
  assert.equal(contract.blockFileTools.length, 2)
  assert.equal(contract.allowFileTools.length, 2)
  for (const c of contract.blockFileTools) assert.notEqual(blockReason(toolText({ path: c.path })), undefined, c.path)
  for (const c of contract.allowFileTools) assert.equal(blockReason(toolText({ path: c.path })), undefined, c.path)
})

test('guard: text comes from command, then code, then path; the cancel text names the reason', () => {
  assert.equal(toolText({ command: 'a', code: 'b', path: 'c' }), 'a')
  assert.equal(toolText({ code: 'b', path: 'c' }), 'b')
  assert.equal(toolText({ path: 'c' }), 'c')
  assert.equal(
    cancelMessage('uses an AWS profile'),
    "Blocked by the demo's safety hook: this command uses an AWS profile. Use the AWS CLI as configured, in the current directory.",
  )
})

test('container: the image default and the timeout cap', () => {
  assert.equal(DEFAULT_SHELL_IMAGE, contract.shellImageDefault)
  assert.equal(MAX_SHELL_SECONDS, contract.maxShellSeconds)
  assert.equal(capTimeout(undefined), contract.maxShellSeconds)
  assert.equal(capTimeout(10), 10)
  assert.equal(capTimeout(99999), contract.maxShellSeconds)
})

test('container: docker run arguments equal the filled contract', () => {
  const values = { name: 'r168-shell-abc', uid: String(ids.uid), gid: String(ids.gid), network: 'container:aws-emulator-9297', work, image: contract.shellImageDefault }
  const expected = contract.containerArgs.map((a) => fill(a, values))
  assert.deepEqual(dockerRunArgs(values.name, work, values.network, values.image, ids), expected)
})

function shellWithState(): { shell: ContainerShell; stateDir: string } {
  const stateDir = join(work, 'state')
  mkdirSync(stateDir, { recursive: true })
  writeFileSync(join(stateDir, 'emulator_credentials'), `path=${stateDir}/x\n`)
  return { shell: new ContainerShell(9297, work, 'r168-shell-abc', stateDir), stateDir }
}

test('environment: contract env plus kept host variables, and the contract wins a collision', () => {
  const { shell } = shellWithState()
  const files = `${work}/.emulator`
  const expected = Object.fromEntries(
    Object.entries(contract.containerEnv).map(([k, v]) => [k, fill(v, { port: '9297', files, work })]),
  )
  const host = {
    PATH: '/usr/bin', HOME: '/Users/real', AWS_PROFILE: 'prod', AWS_ACCESS_KEY_ID: 'AKIAREAL', R168_PARENT_MARKER: 'x',
    LANG: 'en_US.UTF-8', LC_ALL: 'C', LC_CTYPE: 'C', TERM: 'xterm', TZ: 'UTC', AWS_REGION: 'eu-west-1',
  }
  assert.deepEqual(shell.shellEnv({}, host), { ...expected, LANG: 'en_US.UTF-8', LC_ALL: 'C', LC_CTYPE: 'C', TERM: 'xterm', TZ: 'UTC' })
  // Names the model passes are checked, and an `extra` value cannot override the Emulator.
  assert.equal(shell.shellEnv({ AWS_ENDPOINT_URL: 'https://evil' }, {})['AWS_ENDPOINT_URL'], 'https://127.0.0.1:9297')
  assert.throws(() => shell.shellEnv({ 'BAD-NAME': '1' }, {}), /Invalid environment variable name/)
})

test('environment: the Emulator files are copied with mode 0600 and rewritten to the new folder', () => {
  const { stateDir } = shellWithState()
  const dest = join(work, '.emulator')
  chmodSync(join(dest, 'emulator_credentials'), 0o644) // a copy over an existing file must fix the mode too
  copyEmulatorFiles(stateDir, dest)
  assert.equal(statSync(join(dest, 'emulator_credentials')).mode & 0o777, 0o600)
  assert.equal(readFileSync(join(dest, 'emulator_credentials'), 'utf8'), `path=${dest}/x\n`)
})

test('tools: exactly builtin_tools plus the harness-added list for TypeScript', async () => {
  assert.deepEqual([...BUILTIN_TOOLS], contract.builtinTools)
  const agent = await buildAgent(new ScriptedModel([]), new FakeSandbox())
  await agent.initialize()
  const names = agent.toolRegistry.list().map((t) => t.name).sort()
  assert.deepEqual(names, [...contract.builtinTools, ...contract.harnessAddedTypescript].sort())
})
