// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: MIT-0
//
// Shared test helpers: the contract file, a scripted model and a fake sandbox. No Docker, no model.

import { readFileSync } from 'node:fs'
import { dirname, resolve } from 'node:path'
import { fileURLToPath } from 'node:url'
import { Model, PosixShellSandbox } from '@strands-agents/sdk'
import type {
  BaseModelConfig,
  ExecuteOptions,
  ExecutionResult,
  Message,
  ModelStreamEvent,
  StreamChunk,
} from '@strands-agents/sdk'

const DEMO = resolve(dirname(fileURLToPath(import.meta.url)), '..', '..')

export interface Contract {
  readonly shellImageDefault: string
  readonly containerArgs: readonly string[]
  readonly containerEnv: Readonly<Record<string, string>>
  readonly keepHostVars: readonly string[]
  readonly builtinTools: readonly string[]
  readonly harnessAddedTypescript: readonly string[]
  readonly maxShellSeconds: number
  readonly reasons: readonly string[]
  readonly block: readonly string[]
  readonly allow: readonly string[]
  readonly blockFileTools: readonly FileCase[]
  readonly allowFileTools: readonly FileCase[]
}
export interface FileCase {
  readonly tool: string
  readonly path: string
}

function field(from: unknown, key: string): unknown {
  if (typeof from !== 'object' || from === null || !(key in from)) throw new Error(`contract.json: missing ${key}`)
  return (from as Record<string, unknown>)[key]
}
function strings(v: unknown, what: string): string[] {
  if (!Array.isArray(v) || !v.every((x): x is string => typeof x === 'string')) throw new Error(`contract.json: ${what} must be a list of strings`)
  return v
}
function fileCases(v: unknown, what: string): FileCase[] {
  if (!Array.isArray(v)) throw new Error(`contract.json: ${what} must be a list`)
  return v.map((c) => {
    const tool = field(c, 'tool')
    const path = field(c, 'path')
    if (typeof tool !== 'string' || typeof path !== 'string') throw new Error(`contract.json: bad ${what} entry`)
    return { tool, path }
  })
}

/** tests/contract.json, validated field by field. */
export function loadContract(): Contract {
  const raw: unknown = JSON.parse(readFileSync(resolve(DEMO, 'tests', 'contract.json'), 'utf8'))
  const guard = field(raw, 'guard')
  const image = field(raw, 'shell_image_default')
  const max = field(raw, 'max_shell_seconds')
  const env = field(raw, 'container_env')
  if (typeof image !== 'string' || typeof max !== 'number' || typeof env !== 'object' || env === null) {
    throw new Error('contract.json: bad scalar fields')
  }
  return {
    shellImageDefault: image,
    containerArgs: strings(field(raw, 'container_args'), 'container_args'),
    containerEnv: Object.fromEntries(Object.entries(env).map(([k, v]) => [k, String(v)])),
    keepHostVars: strings(field(raw, 'keep_host_vars'), 'keep_host_vars'),
    builtinTools: strings(field(raw, 'builtin_tools'), 'builtin_tools'),
    harnessAddedTypescript: strings(field(field(raw, 'harness_added_tools'), 'typescript'), 'harness_added_tools.typescript'),
    maxShellSeconds: max,
    reasons: strings(field(guard, 'reasons'), 'guard.reasons'),
    block: strings(field(guard, 'block'), 'guard.block'),
    allow: strings(field(guard, 'allow'), 'guard.allow'),
    blockFileTools: fileCases(field(guard, 'block_file_tools'), 'guard.block_file_tools'),
    allowFileTools: fileCases(field(guard, 'allow_file_tools'), 'guard.allow_file_tools'),
  }
}

/** Fill the contract's {placeholders}. */
export function fill(template: string, values: Readonly<Record<string, string>>): string {
  return template.replace(/\{(\w+)\}/g, (whole, key: string) => values[key] ?? whole)
}

export type Step = { readonly tool: string; readonly input: Record<string, unknown> } | { readonly say: string }

/** A model that replays a script: each call yields the next step, then 'end'. */
export class ScriptedModel extends Model<BaseModelConfig> {
  #config: BaseModelConfig = { modelId: 'offline.scripted' }
  #n = 0
  constructor(readonly script: readonly Step[]) {
    super()
  }
  updateConfig(config: BaseModelConfig): void {
    this.#config = { ...this.#config, ...config }
  }
  getConfig(): BaseModelConfig {
    return this.#config
  }
  async *stream(_messages: Message[]): AsyncIterable<ModelStreamEvent> {
    const step = this.script[this.#n++] ?? { say: 'end' }
    yield { type: 'modelMessageStartEvent', role: 'assistant' }
    if ('tool' in step) {
      yield { type: 'modelContentBlockStartEvent', start: { type: 'toolUseStart', name: step.tool, toolUseId: `call${this.#n}` } }
      yield { type: 'modelContentBlockDeltaEvent', delta: { type: 'toolUseInputDelta', input: JSON.stringify(step.input) } }
      yield { type: 'modelContentBlockStopEvent' }
      yield { type: 'modelMessageStopEvent', stopReason: 'toolUse' }
    } else {
      yield { type: 'modelContentBlockStartEvent' }
      yield { type: 'modelContentBlockDeltaEvent', delta: { type: 'textDelta', text: step.say } }
      yield { type: 'modelContentBlockStopEvent' }
      yield { type: 'modelMessageStopEvent', stopReason: 'endTurn' }
    }
  }
}

/** A sandbox that runs nothing and records every command it is asked to run. */
export class FakeSandbox extends PosixShellSandbox {
  readonly commands: string[] = []
  async *executeStreaming(command: string, _options?: ExecuteOptions): AsyncGenerator<StreamChunk | ExecutionResult, void, undefined> {
    this.commands.push(command)
    yield { type: 'executionResult', exitCode: 0, stdout: '', stderr: '', outputFiles: [] }
  }
}
