// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: MIT-0
//
// The fence: read, write and edit refuse any path outside the work directory, and the refusal
// happens before a single `docker exec` is started. A fake `docker` on PATH records every call,
// so these tests need no Docker.

import assert from 'node:assert/strict'
import { chmodSync, mkdirSync, mkdtempSync, readFileSync, existsSync, realpathSync, writeFileSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { test } from 'node:test'
import { AfterToolCallEvent } from '@strands-agents/sdk'
import { buildAgent } from '../src/agent.ts'
import { ContainerShell } from '../src/container-shell.ts'
import { ScriptedModel } from './helpers.ts'

const root = realpathSync(mkdtempSync(join(tmpdir(), 'r168-fence-')))
const work = join(root, 'out', 'work')
const bin = join(root, 'bin')
const dockerLog = join(root, 'docker.log')
mkdirSync(work, { recursive: true })
mkdirSync(bin)
writeFileSync(join(bin, 'docker'), `#!/bin/sh\nprintf '%s\\n' "$*" >> '${dockerLog}'\n`)
chmodSync(join(bin, 'docker'), 0o755)
process.env['PATH'] = `${bin}:${process.env['PATH'] ?? ''}`
const shell = new ContainerShell(9297, work, 'r168-shell-fence', join(root, 'no-emulator'))
const dockerCalls = (): string => (existsSync(dockerLog) ? readFileSync(dockerLog, 'utf8') : '')

const OUTSIDE = ['/etc/passwd', '../outside.txt', '../../etc/passwd', `${work}/../x`, `${work}-sibling/x`, '/Users/someone/.ssh/id_rsa']
const INSIDE = ['report.md', `${work}/report.md`, 'sub/dir/../file.txt', work]

test('fence: paths outside the work directory are refused, inside ones resolve', () => {
  for (const p of OUTSIDE) assert.throws(() => shell.inside(p), /outside the work directory/, p)
  for (const p of INSIDE) assert.doesNotThrow(() => shell.inside(p), p)
  assert.throws(() => shell.inside('/etc/passwd'), new RegExp(work.replaceAll('/', '\\/')))
})

test('fence: the sandbox file API refuses outside paths before docker runs', async () => {
  for (const p of OUTSIDE) {
    await assert.rejects(shell.readFile(p), /outside the work directory/)
    await assert.rejects(shell.writeFile(p, new Uint8Array()), /outside the work directory/)
    await assert.rejects(shell.removeFile(p), /outside the work directory/)
    await assert.rejects(shell.listFiles(p), /outside the work directory/)
  }
  assert.equal(dockerCalls(), '')
})

test('fence: read, write and edit tools report an error for an outside path and never reach docker', async () => {
  const script = [
    { tool: 'read', input: { path: '/etc/passwd' } },
    { tool: 'write', input: { path: '/etc/evil', content: 'x' } },
    { tool: 'edit', input: { path: '/etc/hosts', old_str: 'a', new_str: 'b' } },
  ]
  const agent = await buildAgent(new ScriptedModel(script), shell)
  const results: { status: string; text: string }[] = []
  agent.addHook(AfterToolCallEvent, (ev) => {
    results.push({ status: ev.result.status, text: ev.result.content.map((c) => ('text' in c ? c.text : '')).join('') })
  })
  await agent.invoke('go')
  assert.equal(results.length, 3)
  for (const r of results) {
    assert.equal(r.status, 'error')
    assert.match(r.text, /outside the work directory/)
  }
  // The harness's own startup commands (its environment plugin) do run in the container; the three
  // outside paths must not appear in any of them.
  assert.doesNotMatch(dockerCalls(), /\/etc\/(passwd|evil|hosts)/)
})

test('fence: a path inside the work directory does reach docker exec, with the contract environment', async () => {
  await shell.readFile('report.md')
  const calls = dockerCalls()
  assert.match(calls, /^exec --user \d+:\d+ -w /m)
  assert.match(calls, new RegExp(`-e HOME=${work}`))
  assert.match(calls, /-e AWS_ENDPOINT_URL=https:\/\/127\.0\.0\.1:9297/)
  assert.doesNotMatch(calls, /AWS_PROFILE|AWS_ACCESS_KEY_ID/)
})
