// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: MIT-0
//
// R168 in TypeScript: a Strands harness agent that builds AWS resources, safely, on AWS Emulator.
//
//   node --import tsx src/agent.ts --task task.md --run-id 2612071530ab [--model bedrock/...] [--port 9297]
//
// Two sets of AWS settings are in play, on purpose. The MODEL runs on Amazon Bedrock with your
// normal AWS credentials: the only thing that talks to your real account. The agent's SHELL and
// file tools run in a Docker container (container-shell.ts) that sees only out/work/ and the
// Emulator's network. The safety hook (guard.ts) stays on as a speed bump on what the model types.

import { existsSync, mkdirSync, readFileSync, writeFileSync } from 'node:fs'
import { dirname, join, resolve } from 'node:path'
import { parseArgs } from 'node:util'
import { fileURLToPath, pathToFileURL } from 'node:url'
import { BeforeToolCallEvent } from '@strands-agents/sdk'
import type { Agent, Model, Sandbox } from '@strands-agents/sdk'
import { createHarness } from '@strands-agents/harness'
import {
  CONTAINER_PREFIX,
  ContainerShell,
  SHELL_IMAGE,
  SandboxError,
  emulatorNetwork,
  emulatorStateDir,
  withShellContainer,
} from './container-shell.ts'
import { makeGuardHook } from './guard.ts'

// <R168>/typescript/src/agent.ts -> <R168>
const HERE = resolve(dirname(fileURLToPath(import.meta.url)), '..', '..')

export const DEFAULT_MODEL = 'bedrock/global.anthropic.claude-sonnet-5-5' // ACTIVE in us-west-2, read 2026-12-17
export const DEFAULT_PORT = 9297

const INSTRUCTIONS = `\
You are running a live demo. Every AWS CLI command you run goes to the AWS Emulator, a local
emulator of the AWS APIs, never to a real AWS account. Work only in the current directory, only
use the AWS CLI and files here, do not install anything, and do not delete anything. The file
tools need absolute paths, and only paths inside the current directory work.
Keep your commentary short: say what you are about to do in one line, then do it.
`

// Pins exactly these built-in tools: no subagent (it would run tools the hook never sees), no web
// access. test/agent.test.ts checks the tool set the agent really ends up with.
export const BUILTIN_TOOLS = ['shell', 'read', 'write', 'edit'] as const

/** Create the harness agent with the given shell and the guard hook. Makes no model call. */
export async function buildAgent(model: Model | string, sandbox: Sandbox, logFile?: string): Promise<Agent> {
  const agent = await createHarness({
    model,
    instructions: INSTRUCTIONS,
    builtinTools: [...BUILTIN_TOOLS],
    session: false, // each demo run starts fresh
    memory: false, // and remembers nothing between runs
    skills: false,
    sandbox,
    // backgroundTasks stays at the harness default, as in agent.py.
  })
  const hook = makeGuardHook(logFile === undefined ? {} : { logFile })
  agent.addHook(BeforeToolCallEvent, hook)
  return agent
}

/** An error message when `model` would be routed to a provider other than Bedrock. */
export function modelProviderError(model: string): string | undefined {
  const slash = model.indexOf('/')
  if (slash < 0 || model.slice(0, slash) === 'bedrock') return undefined // a bare id is a Bedrock id
  return `--model must start with bedrock/ (got '${model.slice(0, slash)}/'). This demo runs the model on Amazon Bedrock.`
}

/** Run the agent on `task` and print the time, tool calls and token usage. */
async function runTask(model: string, sandbox: Sandbox, task: string, label: string, logFile: string): Promise<void> {
  const agent = await buildAgent(model, sandbox, logFile)
  console.log(`Model: ${model}   Shell: ${label}   Work dir: ${process.cwd()}\n`)
  const t0 = Date.now()
  const result = await agent.invoke(task)
  const elapsed = (Date.now() - t0) / 1000

  const usage = result.metrics?.accumulatedUsage
  const toolCalls = Object.values(result.metrics?.toolMetrics ?? {}).reduce((sum, m) => sum + m.callCount, 0)
  const cacheRead = usage?.cacheReadInputTokens ?? 0
  console.log(`\n${'-'.repeat(72)}`)
  console.log(
    `Agent finished in ${elapsed.toFixed(0)}s  |  tool calls: ${toolCalls}  |  ` +
      `tokens in: ${usage?.inputTokens ?? '?'}  out: ${usage?.outputTokens ?? '?'}` +
      (cacheRead ? `  cache read: ${cacheRead}` : ''),
  )
}

const fail = (text: string): number => {
  console.error(`ERROR: ${text}`)
  return 2
}

/** The whole CLI. Returns the exit code: 0 success, 2 usage or preflight or container error, 1 anything else. */
export async function main(argv: readonly string[], env: NodeJS.ProcessEnv = process.env): Promise<number> {
  let values
  try {
    ;({ values } = parseArgs({
      args: [...argv],
      options: {
        task: { type: 'string', default: join(HERE, 'task.md') },
        'run-id': { type: 'string' },
        model: { type: 'string', default: env['R168_MODEL'] || DEFAULT_MODEL },
        port: { type: 'string', default: env['EMULATOR_PORT'] || String(DEFAULT_PORT) },
        workdir: { type: 'string', default: join(HERE, 'out', 'work') },
      },
      strict: true,
    }))
  } catch (error) {
    return fail(error instanceof Error ? error.message : String(error))
  }
  const runId = values['run-id']
  if (runId === undefined || !/^[a-z0-9]{1,32}$/.test(runId)) {
    return fail('--run-id must be 1 to 32 lowercase letters or digits.')
  }
  const model = values.model
  const providerError = modelProviderError(model)
  if (providerError !== undefined) return fail(providerError)
  const port = Number(values.port)
  if (!Number.isInteger(port) || port < 1 || port > 65535) return fail(`--port must be a port number, got '${values.port}'.`)

  if (process.platform === 'win32') {
    return fail("this demo's Emulator shell wrapper is for macOS and Linux (use WSL on Windows).")
  }
  if (!existsSync(join(emulatorStateDir(port), 'emulator_credentials'))) {
    return fail(`no Emulator running on port ${port}. Start it with ../_shared/emulator/start-emulator.sh ${port}`)
  }
  if (env['AWS_ENDPOINT_URL']) {
    return fail(
      'AWS_ENDPOINT_URL is set in this shell, so the model would call the Emulator instead of Bedrock. Unset it.',
    )
  }
  try {
    const task = readFileSync(values.task, 'utf8').replaceAll('{RUN_ID}', runId)
    const work = resolve(values.workdir)
    mkdirSync(work, { recursive: true })
    const logFile = join(dirname(work), 'tool-calls.log')
    writeFileSync(logFile, `# Tool calls, run ${runId}, model ${model}\n\n`)
    process.chdir(work) // the shell and the file tools resolve relative paths here

    const network = await emulatorNetwork(port)
    await withShellContainer(`${CONTAINER_PREFIX}${runId}`, work, network, async (name) => {
      const label = `Docker container ${name} (${SHELL_IMAGE})`
      await runTask(model, new ContainerShell(port, work, name), task, label, logFile)
    })
    return 0
  } catch (error) {
    if (error instanceof SandboxError) return fail(error.message)
    console.error(`ERROR: ${error instanceof Error ? error.message : String(error)}`)
    return 1
  }
}

// Run only when started from the command line, so tests can import this file.
if (process.argv[1] !== undefined && import.meta.url === pathToFileURL(process.argv[1]).href) {
  const code = await main(process.argv.slice(2))
  // The harness can hold handles open, so exit explicitly, after stdout and stderr are flushed.
  process.stderr.write('', () => process.stdout.write('', () => process.exit(code)))
}
