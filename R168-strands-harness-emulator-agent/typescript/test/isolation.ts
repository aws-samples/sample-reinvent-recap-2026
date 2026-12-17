// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: MIT-0
//
// Live Docker test: from inside the agent's shell container, your real files and environment are gone.
//
// Needs Docker and the Emulator container (./run.sh --setup-only). Starts the shell container exactly
// as agent.ts does, runs commands through ContainerShell (the same path the agent's tools use), then
// removes the container and checks it is gone. Makes no AWS call: the only endpoint is the Emulator.
// It prints the same 14 lines as tests/test_container_isolation.py.
//
//   tests/run-tests.sh --lang typescript --docker

import { execFileSync } from 'node:child_process'
import { mkdtempSync, readdirSync, realpathSync, statSync } from 'node:fs'
import { homedir, tmpdir } from 'node:os'
import { join } from 'node:path'
import type { ExecutionResult } from '@strands-agents/sdk'
import { CONTAINER_PREFIX, ContainerShell, SandboxError, emulatorNetwork, withShellContainer } from '../src/container-shell.ts'

const MARKER = 'R168_PARENT_MARKER'
// The Emulator's account is twelve zeros. It is built at run time, never written as a literal.
const EMULATOR_ACCOUNT = '0'.repeat(12)

interface Check {
  readonly what: string
  readonly command: string
  readonly passed: (r: ExecutionResult) => boolean
}

const hms = (): string => new Date().toTimeString().slice(0, 8).replaceAll(':', '')

async function main(): Promise<number> {
  const port = Number(process.env['EMULATOR_PORT'] || '9297')
  const home = homedir()
  const hostAws = join(home, '.aws')
  process.env[MARKER] = 'parent-only-value' // set on the parent: it must not appear in the container
  const name = `${CONTAINER_PREFIX}test${hms()}`
  let failed = 0
  let network: string
  try {
    network = await emulatorNetwork(port)
  } catch (error) {
    if (!(error instanceof SandboxError)) throw error
    console.log(`FAIL cannot run the live test: ${error.message}`)
    return 1
  }

  // The control: the same paths and variable do exist on the host side.
  const present = isDir(hostAws) ? readdirSync(hostAws).sort() : []
  console.log(`host ${hostAws} on this machine holds: ${present.join(', ') || 'nothing'}; parent ${MARKER} is set: True`)

  const work = realpathSync(mkdtempSync(join(tmpdir(), 'r168-iso-')))
  await withShellContainer(name, work, network, async (container) => {
    const shell = new ContainerShell(port, work, container)
    const checks: Check[] = [
      { what: `host ${hostAws} is not reachable`, command: `ls -la ${hostAws}`, passed: (r) => r.exitCode !== 0 },
      { what: `host ${hostAws}/credentials cannot be read`, command: `cat ${hostAws}/credentials`, passed: (r) => r.exitCode !== 0 },
      { what: `host ${hostAws}/config cannot be read`, command: `cat ${hostAws}/config`, passed: (r) => r.exitCode !== 0 },
      { what: '~/.aws/credentials (HOME) cannot be read', command: 'cat ~/.aws/credentials', passed: (r) => r.exitCode !== 0 },
      { what: `host home ${home} is not mounted`, command: `ls ${home}/Documents ${home}/Library`, passed: (r) => r.exitCode !== 0 },
      { what: 'HOME is not the host home', command: 'printf %s "$HOME"', passed: (r) => r.stdout === work && r.stdout !== home },
      { what: `parent variable ${MARKER} is absent`, command: `printf %s "\${${MARKER}:-absent}"`, passed: (r) => r.stdout === 'absent' },
      {
        what: 'no process in the container holds the marker',
        command: `cat /proc/[0-9]*/environ 2>/dev/null | tr '\\0' '\\n' | grep -c ${MARKER} || true`,
        passed: (r) => r.stdout.trim() === '0',
      },
      { what: 'only container processes are visible', command: 'ls -d /proc/[0-9]* | wc -l', passed: (r) => Number(r.stdout.trim() || '99') < 10 },
      { what: 'no Docker socket', command: 'test -S /var/run/docker.sock || test -S /run/docker.sock', passed: (r) => r.exitCode !== 0 },
      { what: 'not root', command: 'id -u', passed: (r) => r.stdout.trim() !== '0' },
      { what: 'no capabilities', command: 'grep CapEff /proc/self/status', passed: (r) => (r.stdout.trim().split(/\s+/).at(-1) ?? 'x').replaceAll('0', '') === '' },
      {
        what: 'the Emulator answers on 127.0.0.1',
        command: 'aws sts get-caller-identity --query Account --output text',
        passed: (r) => r.stdout.trim() === EMULATOR_ACCOUNT,
      },
    ]
    for (const { what, command, passed } of checks) {
      const result = await shell.execute(command)
      const ok = passed(result)
      if (!ok) failed += 1
      const shown = (result.stdout.trim() || result.stderr.trim()).split('\n')[0] ?? ''
      console.log(`${ok ? 'ok  ' : 'FAIL'} ${what}  [exit ${result.exitCode}: ${shown.slice(0, 90)}]`)
    }
  })

  const left = execFileSync('docker', ['ps', '-a', '--filter', `name=${name}`, '--format', '{{.Names}}'], { encoding: 'utf8' }).trim()
  if (left !== '') failed += 1
  console.log(`${left === '' ? 'ok  ' : 'FAIL'} container ${name} removed afterwards  [docker ps -a: ${left || 'none'}]`)
  return failed > 0 ? 1 : 0
}

function isDir(path: string): boolean {
  try {
    return statSync(path).isDirectory()
  } catch {
    return false
  }
}

process.exitCode = await main()
