import { execFile } from 'node:child_process'
import { existsSync } from 'node:fs'
import { readFile } from 'node:fs/promises'
import { homedir } from 'node:os'
import { join } from 'node:path'

const windows = process.platform === 'win32'

export function defaultBash(): string {
  if (!windows) return 'bash'
  const roots = [process.env.ProgramW6432, process.env.ProgramFiles, process.env['ProgramFiles(x86)'],
    process.env.LOCALAPPDATA && join(process.env.LOCALAPPDATA, 'Programs')]
  for (const root of roots) {
    if (!root) continue
    const bash = join(root, 'Git', 'bin', 'bash.exe')
    if (existsSync(bash)) return bash
  }
  return 'bash.exe'
}

export function expandHome(path: string): string {
  if (path === '~') return homedir()
  if (/^~[/\\]/.test(path)) return join(homedir(), path.slice(2))
  return path
}

function run(file: string, args: string[], env = process.env, signal?: AbortSignal): Promise<string> {
  return new Promise((resolve, reject) => {
    const child = execFile(file, args, { env, signal, timeout: 3000, windowsHide: true },
      (error, stdout, stderr) => {
        if (error) reject(new Error(stderr.trim() || (error.killed ? 'Command timed out' : error.message)))
        else resolve(stdout)
      })
    child.stdin?.on('error', () => {})
    child.stdin?.end()
  })
}

export function runScript(bash: string, script: string, ...args: string[]): Promise<string> {
  const env = { ...process.env, ORCHESTRATOR_STATUSLINE_READ_ONLY: '1' }
  delete env.BASH_ENV
  return run(bash, ['--noprofile', '--norc', script, ...args], env)
}

export async function runStatusline(bash: string, skill: string, workspace: string): Promise<string> {
  const script = join(skill, 'scripts', 'statusline.sh')
  if (!(await readFile(script, 'utf8')).includes('ORCHESTRATOR_STATUSLINE_READ_ONLY')) {
    throw new Error('Update the orchestrator skill to a version with read-only statusline support')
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
  ].find((candidate): candidate is string => !!candidate && existsSync(candidate))
  const configured = process.env.ORCA_CLI_COMMAND
  const cli = (windows ? configured?.replace(/\.cmd$/i, '.exe') : configured) || bundled || executable
  const output = await run(cli, ['plugin', 'open', 'local.orchestrator-status', '--panel',
    'orchestrator-status', '--environment', 'local', '--json'], process.env, signal)
  const result = JSON.parse(output)
  if (result.ok !== true) throw new Error(result.error?.message ?? 'Could not open Orchestrator Status')
}
