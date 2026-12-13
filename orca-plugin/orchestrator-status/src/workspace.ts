import { readFile, readdir } from 'node:fs/promises'
import { isAbsolute, join, normalize } from 'node:path'
import type { OrcaWorkerApi } from 'orca/worker'

export type Config = {
  level: 'super' | 'sub'
  name?: string
  projects?: { name: string }[]
  limits?: { context?: { reset?: number; hard?: number } }
}

export type Owner = { path: string; name: string; config: Config }

export async function readOptional(path: string): Promise<string> {
  try {
    return await readFile(path, 'utf8')
  } catch (error) {
    if ((error as NodeJS.ErrnoException).code === 'ENOENT') return ''
    throw error
  }
}

export async function readConfig(path: string): Promise<Config | null> {
  const text = await readOptional(join(path, '.orchestrator.json'))
  if (!text) return null
  const config = JSON.parse(text.replace(/^\uFEFF/, ''))
  return config?.level === 'super' || config?.level === 'sub' ? config : null
}

export function localPath(row: { path: string; hostId: string | null }): boolean {
  return (row.hostId === 'local' || row.hostId === null) && isAbsolute(row.path)
}

export async function discoverSuper(paths: string[]): Promise<string | null> {
  for (const path of new Set(paths)) {
    const config = await readConfig(path).catch(() => null)
    if (config?.level === 'super') return path
  }
  return null
}

export async function readSubs(workspace: string): Promise<Owner[]> {
  const listing = await readdir(join(workspace, 'subs'), { withFileTypes: true }).catch((error) => {
    if (error.code === 'ENOENT') return []
    throw error
  })
  const owners = await Promise.all(listing.filter((entry) => entry.isDirectory() || entry.isSymbolicLink())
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
