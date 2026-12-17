// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: MIT-0
//
// The agent's shell lives in a Docker container. The Strands TypeScript SDK's DockerSandbox only
// knows `docker exec`: it runs commands in a container that already exists. So the container
// is started right here, in plain sight, with the same flags the Python and Rust agents use
// (tests/contract.json). The safety comes from those flags, not from the SDK:
//   - the container sees only the work directory (mounted at the same path), nothing else;
//   - it runs as your uid, with no capabilities, no new privileges and a read-only root;
//   - it joins the Emulator container's network, so 127.0.0.1:<port> is the Emulator.

import { execFile } from 'node:child_process'
import { chmodSync, existsSync, mkdirSync, readFileSync, statSync, writeFileSync } from 'node:fs'
import { homedir } from 'node:os'
import { join, posix } from 'node:path'
import { DockerSandbox } from '@strands-agents/sdk/sandbox/docker'
import type { ExecuteOptions, ExecutionResult, FileInfo, StreamChunk } from '@strands-agents/sdk'

export const DEFAULT_SHELL_IMAGE = 'amazon/aws-cli:2.43.7' // has sh, coreutils, python3, jq and the AWS CLI
export const SHELL_IMAGE: string = process.env['R168_SHELL_IMAGE'] || DEFAULT_SHELL_IMAGE
export const CONTAINER_PREFIX = 'r168-shell-'
export const EMULATOR_FILES = ['emulator_credentials', 'config', 'ca.pem'] as const
// The model picks a per-command timeout (or none). This is the most any one command may take.
export const MAX_SHELL_SECONDS = 300
// The host variables a command keeps. PATH, SHELL and TMPDIR are host paths, so the image's own win.
export const KEEP_HOST_VARS = ['LANG', 'LC_*', 'TERM', 'TZ'] as const
const CONTAINER_NAME = /^r168-shell-[a-z0-9-]{1,40}$/
const ENV_KEY = /^[A-Za-z_][A-Za-z0-9_]*$/

/** The shell container could not be started (Docker not running, no Emulator container, ...). */
export class SandboxError extends Error {}

export function emulatorStateDir(port: number): string {
  return join(homedir(), '.aws', 'emulator', String(port))
}

/** Name of the Emulator container that ../_shared/emulator/start-emulator.sh starts. */
export function emulatorContainer(port: number): string {
  return `aws-emulator-${port}`
}

/** The variables from the AWS Emulator user guide. File paths point at copies inside the work directory. */
export function emulatorEnv(port: number, filesDir: string): Record<string, string> {
  return {
    AWS_ENDPOINT_URL: `https://127.0.0.1:${port}`,
    AWS_SHARED_CREDENTIALS_FILE: `${filesDir}/emulator_credentials`,
    AWS_CONFIG_FILE: `${filesDir}/config`,
    AWS_CA_BUNDLE: `${filesDir}/ca.pem`,
    NODE_EXTRA_CA_CERTS: `${filesDir}/ca.pem`,
    AWS_EC2_METADATA_DISABLED: 'true',
    AWS_DISABLE_HOST_PREFIX_INJECTION: 'true',
    AWS_REGION: 'us-east-1',
    AWS_DEFAULT_REGION: 'us-east-1',
    AWS_PAGER: '',
  }
}

/** Copy the Emulator's credentials, config and certificate into `dest` (mode 0600), pointing at `dest`. */
export function copyEmulatorFiles(srcDir: string, dest: string): void {
  for (const name of EMULATOR_FILES) {
    const source = join(srcDir, name)
    if (!existsSync(source) || !statSync(source).isFile()) continue
    mkdirSync(dest, { recursive: true, mode: 0o700 })
    const data = readFileSync(source, 'utf8').replaceAll(srcDir, dest)
    const target = join(dest, name)
    writeFileSync(target, data, { mode: 0o600 })
    chmodSync(target, 0o600) // writeFile keeps the old mode of an existing file
  }
}

const keptHostVar = (name: string): boolean =>
  KEEP_HOST_VARS.some((p) => (p.endsWith('*') ? name.startsWith(p.slice(0, -1)) : name === p))

export interface Ids {
  readonly uid: number
  readonly gid: number
}

export function currentIds(): Ids {
  if (process.getuid === undefined || process.getgid === undefined) {
    throw new SandboxError('This demo needs macOS or Linux (use WSL on Windows).')
  }
  return { uid: process.getuid(), gid: process.getgid() }
}

/**
 * The `docker run` argv for the shell container. It mounts the work directory and nothing else:
 * no host home, no ~/.aws, no Docker socket. The work directory is mounted at the same path, so
 * paths in the prompt, the file tools and verify.sh all agree.
 */
export function dockerRunArgs(
  name: string,
  work: string,
  network: string,
  image: string = SHELL_IMAGE,
  ids: Ids = currentIds(),
): string[] {
  return [
    'docker', 'run', '-d', '--rm',
    '--name', name,
    '--label', 'demo=r168',
    '--user', `${ids.uid}:${ids.gid}`, // your uid, so files in out/work stay yours; never root
    '--cap-drop=ALL',
    '--security-opt', 'no-new-privileges',
    '--read-only',
    '--tmpfs', '/tmp:rw,nosuid,nodev,size=64m',
    '--pids-limit', '256',
    '--memory', '1g',
    // The Emulator's certificate names only 127.0.0.1 and localhost, so the shell joins the
    // Emulator container's network, where 127.0.0.1:<port> is the Emulator.
    '--network', network,
    '-e', `HOME=${work}`,
    '-v', `${work}:${work}`,
    '-w', work,
    '--entrypoint', 'sleep',
    image,
    'infinity',
  ]
}

interface DockerResult {
  readonly status: number
  readonly stdout: string
  readonly stderr: string
}

/** Run `docker <args>`. A missing docker or a timeout becomes a SandboxError; a non-zero exit is returned. */
function docker(args: readonly string[], timeoutSeconds = 30): Promise<DockerResult> {
  return new Promise((resolve, reject) => {
    execFile('docker', [...args], { timeout: timeoutSeconds * 1000, encoding: 'utf8' }, (error, stdout, stderr) => {
      if (error === null) return resolve({ status: 0, stdout, stderr })
      if ('code' in error && error.code === 'ENOENT') {
        return reject(new SandboxError('docker is not installed or not on PATH. Install Docker Desktop.'))
      }
      if (error.killed) {
        return reject(new SandboxError(`docker ${args[0] ?? ''} did not answer in ${timeoutSeconds}s. Is Docker running?`))
      }
      resolve({ status: typeof error.code === 'number' ? error.code : 1, stdout, stderr })
    })
  })
}

/** `container:<emulator>` when Docker runs and the Emulator container is up, else SandboxError. */
export async function emulatorNetwork(port: number): Promise<string> {
  if ((await docker(['info', '--format', '{{.ServerVersion}}'])).status !== 0) {
    throw new SandboxError(
      "Docker is not running. The agent's shell runs in a container: start Docker Desktop (or your Docker daemon) and retry.",
    )
  }
  const name = emulatorContainer(port)
  const state = await docker(['inspect', '--format', '{{.State.Running}}', name])
  if (state.stdout.trim() !== 'true') {
    throw new SandboxError(
      `No running Emulator container ${name}. The shell container joins its network. Start it with ` +
        `EMULATOR_MODE=docker ../_shared/emulator/start-emulator.sh ${port}`,
    )
  }
  return `container:${name}`
}

/** Start the shell container, run `use` with its name, and always remove it on the way out. */
export async function withShellContainer<T>(
  name: string,
  work: string,
  network: string,
  use: (name: string) => Promise<T>,
  image: string = SHELL_IMAGE,
): Promise<T> {
  if (!CONTAINER_NAME.test(name)) {
    throw new SandboxError(`Container name must match ${CONTAINER_NAME.source}, got '${name}'`)
  }
  const started = await docker(dockerRunArgs(name, work, network, image).slice(1), 600) // the first run pulls the image
  if (started.status !== 0) {
    await docker(['rm', '-f', name]) // a failed `run` can still leave a created container
    throw new SandboxError(`Could not start the shell container ${name}: ${started.stderr.trim()}`)
  }
  try {
    return await use(name)
  } finally {
    await docker(['rm', '-f', name]) // idempotent: the launcher's exit trap runs the same command
  }
}

/** The most one command may take, in seconds. */
export function capTimeout(requested: number | undefined): number {
  return requested === undefined ? MAX_SHELL_SECONDS : Math.min(requested, MAX_SHELL_SECONDS)
}

/**
 * The SDK's DockerSandbox, pointed at the Emulator, plus a fence on every file path.
 * `docker exec` passes only the `-e` variables given here, never this process's environment.
 */
export class ContainerShell extends DockerSandbox {
  readonly #workdir: string
  readonly #env: Record<string, string>

  constructor(port: number, workdir: string, container: string, stateDir: string = emulatorStateDir(port)) {
    const { uid, gid } = currentIds()
    super({ container, workingDir: workdir, user: `${uid}:${gid}` })
    this.#workdir = workdir
    const filesDir = `${workdir}/.emulator`
    copyEmulatorFiles(stateDir, filesDir)
    this.#env = { ...emulatorEnv(port, filesDir), HOME: workdir }
  }

  /** The complete environment of a command: kept host variables, then `extra`, then the Emulator settings. */
  shellEnv(extra: Record<string, string> = {}, host: NodeJS.ProcessEnv = process.env): Record<string, string> {
    const env: Record<string, string> = {}
    for (const [k, v] of Object.entries(host)) if (v !== undefined && keptHostVar(k)) env[k] = v
    Object.assign(env, extra, this.#env) // the Emulator settings always win
    const bad = Object.keys(env).find((k) => !ENV_KEY.test(k))
    if (bad !== undefined) throw new Error(`Invalid environment variable name: ${bad}`)
    return env
  }

  // The SDK's shell tool passes no env, so this override is what gives every command its environment.
  override executeStreaming(
    command: string,
    options?: ExecuteOptions,
  ): AsyncGenerator<StreamChunk | ExecutionResult, void, undefined> {
    return super.executeStreaming(command, {
      ...options,
      timeout: capTimeout(options?.timeout),
      env: this.shellEnv(options?.env),
    })
  }

  /**
   * `path` made absolute and normalised, or an error when it is outside the work directory.
   * A lexical check: symlinks resolve inside the container, which holds nothing of yours.
   */
  inside(path: string): string {
    // resolve, like Python's join: an absolute `path` replaces the work directory, then `..` is folded away.
    const full = posix.resolve(this.#workdir, path)
    if (full !== this.#workdir && !full.startsWith(`${this.#workdir}/`)) {
      throw new Error(`${path} is outside the work directory ${this.#workdir}. Only files under it are allowed.`)
    }
    return full
  }

  override readFile(path: string): Promise<Uint8Array> {
    return this.#fenced(path, (p) => super.readFile(p))
  }
  override writeFile(path: string, content: Uint8Array): Promise<void> {
    return this.#fenced(path, (p) => super.writeFile(p, content))
  }
  override removeFile(path: string): Promise<void> {
    return this.#fenced(path, (p) => super.removeFile(p))
  }
  override listFiles(path: string): Promise<FileInfo[]> {
    return this.#fenced(path, (p) => super.listFiles(p))
  }

  // A refusal is a rejected promise, so the file tool reports it as a tool error.
  async #fenced<T>(path: string, run: (inside: string) => Promise<T>): Promise<T> {
    return run(this.inside(path))
  }
}
