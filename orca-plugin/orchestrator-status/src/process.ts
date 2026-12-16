import { spawn } from 'node:child_process'
import { realpathSync, statSync } from 'node:fs'
import { homedir } from 'node:os'
import { basename, join, win32 } from 'node:path'
import { readOptional } from './workspace'

const windows = process.platform === 'win32'
const MAX_OUTPUT_BYTES = 1024 * 1024

function isFile(path: string): boolean {
  try {
    return statSync(path).isFile()
  } catch {
    return false
  }
}

function isAbsoluteWindowsPath(path: string): boolean {
  return win32.isAbsolute(path) && win32.parse(path).root.length > 1
}

export function windowsPathEntries(path: string | undefined): string[] {
  return (path ?? '').split(';')
    .map((entry) => entry.trim().replace(/^"(.*)"$/, '$1'))
    .filter(isAbsoluteWindowsPath)
}

function windowsExecutable(executable: string): string | undefined {
  if (isAbsoluteWindowsPath(executable)) return executable
  if (win32.basename(executable) !== executable) return undefined
  return windowsPathEntries(process.env.PATH).map((dir) => win32.join(dir, executable)).find(isFile)
}

function existingExecutable(path: string): string | undefined {
  try {
    const resolved = realpathSync(path)
    if (isFile(resolved)) return resolved
  } catch {
    // The executable may not be installed.
  }
}

export function findWindowsGitBash(env: NodeJS.ProcessEnv, resolveFile = existingExecutable): string | undefined {
  // Orca's worker environment can omit the Program Files variables but include the system drive.
  const drive = env.SYSTEMDRIVE && /^[a-z]:$/i.test(env.SYSTEMDRIVE)
    ? `${env.SYSTEMDRIVE}\\` : win32.parse(env.SystemRoot || env.WINDIR || 'C:\\Windows').root
  const roots = [env.ProgramW6432, env.ProgramFiles, env['ProgramFiles(x86)'],
    win32.join(drive, 'Program Files'), win32.join(drive, 'Program Files (x86)'),
    env.LOCALAPPDATA && win32.join(env.LOCALAPPDATA, 'Programs')]
  function isGitBash(path: string): boolean {
    const resolved = resolveFile(path)
    if (!resolved) return false
    const dirs = [path, resolved].map((file) => win32.basename(win32.dirname(file)).toLowerCase())
    return dirs.every((dir) => !['system32', 'syswow64', 'sysnative'].includes(dir))
  }
  for (const root of roots) {
    if (!root || !isAbsoluteWindowsPath(root)) continue
    const bash = win32.join(root, 'Git', 'bin', 'bash.exe')
    if (isGitBash(bash)) return bash
  }

  for (const dir of windowsPathEntries(env.PATH)) {
    if (!resolveFile(win32.join(dir, 'git.exe'))) continue
    const sibling = win32.join(dir, 'bash.exe')
    if (isGitBash(sibling)) return sibling
    if (win32.basename(dir).toLowerCase() === 'cmd') {
      const bin = win32.join(dir, '..', 'bin', 'bash.exe')
      if (isGitBash(bin)) return bin
    }
  }
}

export function defaultBash(): string {
  if (!windows) return 'bash'
  const bash = findWindowsGitBash(process.env)
  if (bash) return bash
  throw new Error('Git Bash unavailable. Set the Bash path to the Git Bash executable.')
}

export function expandHome(path: string): string {
  if (path === '~') return homedir()
  if (/^~[/\\]/.test(path)) return join(homedir(), path.slice(2))
  return path
}

function run(file: string, args: string[], env = process.env, signal?: AbortSignal): Promise<string> {
  return new Promise((resolve, reject) => {
    if (signal?.aborted) throw new Error('Command aborted')
    const child = spawn(file, args, { env, stdio: ['ignore', 'pipe', 'pipe'], windowsHide: true, detached: !windows })
    const stdout: Buffer[] = []
    const stderr: Buffer[] = []
    function cleanup(): void {
      clearTimeout(timer)
      signal?.removeEventListener('abort', abort)
    }
    function stop(error: Error): void {
      cleanup()
      try {
        if (!windows && child.pid) process.kill(-child.pid, 'SIGKILL')
        else child.kill()
      } catch {
        // The process may already have exited.
      }
      child.stdout.destroy()
      child.stderr.destroy()
      reject(error)
    }
    function abort(): void {
      stop(new Error('Command aborted'))
    }
    function collect(stream: typeof child.stdout, chunks: Buffer[]): void {
      let size = 0
      stream.on('data', (chunk: Buffer) => {
        size += chunk.length
        if (size > MAX_OUTPUT_BYTES) stop(new Error(`${basename(file)} output exceeded 1 MiB`))
        else chunks.push(chunk)
      })
    }

    // A descendant can inherit the pipes, so an exit event alone cannot enforce the deadline.
    const timer = setTimeout(() => stop(new Error(`${basename(file)} timed out`)), 3000)
    signal?.addEventListener('abort', abort, { once: true })
    collect(child.stdout, stdout)
    collect(child.stderr, stderr)
    child.once('error', stop)
    child.once('close', (code, exitSignal) => {
      cleanup()
      if (code === 0) resolve(Buffer.concat(stdout).toString('utf8'))
      else reject(new Error(Buffer.concat(stderr).toString('utf8').trim() ||
        `${basename(file)} exited with ${exitSignal ?? code}`))
    })
  })
}

export function runScript(bash: string, script: string, ...args: string[]): Promise<string> {
  const env = { ...process.env, ORCHESTRATOR_STATUSLINE_READ_ONLY: '1' }
  delete env.BASH_ENV
  const executable = windows ? windowsExecutable(bash) : bash
  if (!executable) return Promise.reject(new Error('Set the Bash path to the Git Bash executable.'))
  return run(executable, ['--noprofile', '--norc', script, ...args], env)
}

export async function runStatusline(bash: string, skill: string, workspace: string): Promise<string> {
  const script = join(skill, 'scripts', 'statusline.sh')
  if (!(await readOptional(script)).includes('ORCHESTRATOR_STATUSLINE_READ_ONLY')) {
    throw new Error('Skill version check failed. Set the skill folder to an orchestrator skill with read-only statusline support.')
  }
  return runScript(bash, script, workspace)
}

export async function openPanel(signal: AbortSignal): Promise<void> {
  const resources = (process as NodeJS.Process & { resourcesPath?: string }).resourcesPath
  const executable = windows ? 'orca.exe' : 'orca'
  const bundled = [
    resources && join(resources, 'bin', executable),
    windows && process.env.LOCALAPPDATA &&
      join(process.env.LOCALAPPDATA, 'Programs', 'orca', 'resources', 'bin', executable),
    process.platform === 'darwin' && '/Applications/Orca.app/Contents/Resources/bin/orca'
  ].find((candidate): candidate is string => !!candidate &&
    (!windows || isAbsoluteWindowsPath(candidate)) && isFile(candidate))
  const configured = process.env.ORCA_CLI_COMMAND
  const cli = windows
    ? (configured ? windowsExecutable(configured.replace(/\.cmd$/i, '.exe')) : bundled ?? windowsExecutable(executable))
    : configured || bundled || executable
  if (!cli) throw new Error('Orca CLI unavailable. Set ORCA_CLI_COMMAND to its executable path.')
  const output = await run(cli, ['plugin', 'open', 'local.orchestrator-status', '--panel',
    'orchestrator-status', '--environment', 'local', '--json'], process.env, signal)
  const result = JSON.parse(output)
  if (result.ok !== true) throw new Error(result.error?.message ?? 'Could not open Orchestrator Status')
}
