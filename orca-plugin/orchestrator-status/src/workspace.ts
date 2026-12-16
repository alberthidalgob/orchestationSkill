import { constants } from 'node:fs'
import { open, readdir, stat } from 'node:fs/promises'
import { isAbsolute, join, normalize } from 'node:path'
import type { OrcaWorkerApi } from 'orca/worker'

export type Config = {
  level: 'super' | 'sub'
  name?: string
  projects?: { name: string }[]
  limits?: { context?: { reset?: number; hard?: number } }
}

export type Owner = { path: string; name: string; config: Config }

const MAX_FILE_BYTES = 1024 * 1024

export async function readOptional(path: string): Promise<string> {
  try {
    const info = await stat(path)
    if (!info.isFile() || info.size > MAX_FILE_BYTES) return ''
    // A file can be replaced between stat and open. On POSIX, opening a FIFO must not block.
    const flags = constants.O_RDONLY | (process.platform === 'win32' ? 0 : constants.O_NONBLOCK)
    const file = await open(path, flags)
    try {
      const current = await file.stat()
      if (!current.isFile() || current.size > MAX_FILE_BYTES) return ''
      const buffer = Buffer.alloc(current.size + 1)
      let offset = 0
      while (offset < buffer.length) {
        const { bytesRead } = await file.read(buffer, offset, buffer.length - offset, offset)
        if (!bytesRead) return buffer.toString('utf8', 0, offset)
        offset += bytesRead
      }
      return '' // The file grew during the read.
    } finally {
      await file.close()
    }
  } catch (error) {
    if ((error as NodeJS.ErrnoException).code === 'ENOENT') return ''
    throw error
  }
}

export async function readConfig(path: string): Promise<Config | null> {
  const text = await readOptional(join(path, '.orchestrator.json'))
  if (!text) return null
  const config = JSON.parse(text.replace(/^\uFEFF/, ''))
  if (config?.level !== 'super' && config?.level !== 'sub') return null
  const { level, name, projects, limits } = config
  const result: Config = { level }
  if (typeof name === 'string') result.name = name
  if (Array.isArray(projects)) {
    result.projects = projects.flatMap((project) =>
      project && typeof project === 'object' && typeof project.name === 'string' ? [{ name: project.name }] : [])
  }
  const context: { reset?: number; hard?: number } = {}
  if (Number.isFinite(limits?.context?.reset)) context.reset = limits.context.reset
  if (Number.isFinite(limits?.context?.hard)) context.hard = limits.context.hard
  if (context.reset !== undefined || context.hard !== undefined) result.limits = { context }
  return result
}

export function localPath(row: { path: string; hostId: string | null }): boolean {
  return (row.hostId === 'local' || row.hostId === null) && isAbsolute(row.path)
}

export async function discoverSuper(paths: string[]): Promise<string | null> {
  const unique = new Map(paths.map((path) => [pathKey(path), path]))
  let workspace: string | null = null
  for (const path of unique.values()) {
    const config = await readConfig(path).catch(() => null)
    if (config?.level !== 'super') continue
    if (workspace) throw new Error('Several supers found: set the workspace path')
    workspace = path
  }
  return workspace
}

export async function readSubs(workspace: string): Promise<Owner[]> {
  const listing = await readdir(join(workspace, 'subs'), { withFileTypes: true }).catch((error) => {
    if (error.code === 'ENOENT') return []
    throw error
  })
  const owners = await Promise.all(listing.filter((entry) => entry.isDirectory())
    .map(async (entry) => {
      const path = join(workspace, 'subs', entry.name)
      const config = await readConfig(path).catch(() => null)
      return config?.level === 'sub' ? { path, name: config.name || entry.name, config } : null
    }))
  return owners.filter((owner): owner is Owner => owner !== null)
    .sort((left, right) => left.name.localeCompare(right.name))
}

export function lockIdentity(lock: string): string | undefined {
  return lock.match(/^(?:- )?Identity:\s*`?([\w:.-]+)\b`?/mi)?.[1]
}

function pathKey(path: string): string {
  const normalized = normalize(path).replace(/[\\/]$/, '')
  return process.platform === 'win32' ? normalized.toLowerCase() : normalized
}

export async function deadSubNames(
  host: OrcaWorkerApi['host'], subs: Owner[], workspaces: { path: string; id: string; hostId: string | null }[]
): Promise<string[]> {
  const workspaceIds = new Map(workspaces.filter(localPath).map((ws) => [pathKey(ws.path), ws.id]))
  const results = await Promise.all(subs.map(async ({ name, path }) => {
    const workspaceId = workspaceIds.get(pathKey(path))
    if (!workspaceId) return null
    const identity = lockIdentity(await readOptional(join(path, 'state', 'lock.md')))
    if (identity?.startsWith('orca_session_id:')) {
      const { agents } = await host.call('agents.list', { workspaceId })
      const sessionId = identity.slice('orca_session_id:'.length)
      return agents.some((agent) => agent.sessionId?.replace(/^orca_session_id:/, '') === sessionId) ? null : name
    }
    if (identity?.startsWith('term_') && host.has('terminal.list')) {
      const { terminals, truncated } = await host.call('terminal.list', { workspaceId })
      return !truncated && !terminals.some((terminal) => terminal.id === identity) ? name : null
    }
    return null
  }).map((result) => result.catch(() => null)))
  return results.filter((name): name is string => name !== null)
}
