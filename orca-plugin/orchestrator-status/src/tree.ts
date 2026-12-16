import { basename, join } from 'node:path'
import type { OpenTask, OwnerState, Pile, Status, TreeSnapshot } from './protocol'
import { cleanText, plainLine } from './status'
import { readConfig, readOptional, readSubs, type Owner } from './workspace'

type Focus =
  | { kind: 'task' | 'project'; name: string; projects: string[] }
  | { kind: 'setup' | 'none' | 'unparsed' }

const pileTypes = ['answer', 'question', 'decision', 'task', 'report'] as const
type PileType = typeof pileTypes[number]
const MAX_TASKS_PER_OWNER = 200

function lines(text: string): string[] {
  return text.replace(/\r/g, '').split('\n')
}

function cleanFocus(value: string): string {
  return plainLine(value.replace(/`/g, ''))
}

export function parseFocus(text: string): Focus {
  const rows = lines(cleanText(text))
  for (const line of rows) {
    const [head, ...parts] = line.split(' · ')
    const task = head.match(/^- task:(.*)/i)
    if (task) {
      const name = cleanFocus(task[1])
      const projects = cleanFocus(parts.map(cleanFocus).find((part) => /^projects:/i.test(part))?.slice(9) ?? '')
      if (name && !/\s/.test(name) && projects) {
        return { kind: 'task', name, projects: projects.split(',').map((project) => project.trim()) }
      }
    }
    const project = head.match(/^- project:(.*)/i)
    if (project) {
      const name = cleanFocus(project[1])
      if (name && !name.includes(',')) return { kind: 'project', name, projects: [name] }
    }
    if (/^- setup:/i.test(head)) return { kind: 'setup' }
  }
  if (rows.some((line) => /^[-*#\s]*(task|project|setup)/i.test(line)) ||
      (rows.some((line) => /\S/.test(line) && !line.startsWith('#')) && !rows.some((line) => line.startsWith('- ')))) {
    return { kind: 'unparsed' }
  }
  return { kind: 'none' }
}

export function focusLabel(focus: Focus, projects?: string[]): string {
  switch (focus.kind) {
    case 'setup': return 'Setup'
    case 'unparsed': return 'Focus file unreadable'
    case 'none': return projects ? 'Out of focus' : 'No focus'
    default: {
      const focusName = focus.kind === 'task' ? focus.name : `${focus.name} (no task)`
      if (!projects) return focus.kind === 'task' ? `${focusName} · ${focus.projects.join(', ')}` : focusName
      return focus.projects.some((project) => projects.some((name) => name.toLowerCase() === project.toLowerCase()))
        ? `In focus: ${focusName}` : 'Out of focus'
    }
  }
}

export function parseTasks(text: string): OpenTask[] {
  const tasks: OpenTask[] = []
  const seen = new Set<string>()
  for (const line of lines(cleanText(text))) {
    const [start, id, title, projects, status, end] = line.split('|').map((cell) => cell.trim())
    if (start !== '' || end !== '' || !id || /^(-+|id)$/i.test(id) || !title || seen.has(id)) continue
    if (/^(closed|cancelled)/.test(status)) continue
    tasks.push({ id, title, projects, status })
    seen.add(id)
  }
  return tasks
}

export function closedPileIds(log: string): Set<string> {
  const ids = lines(log).flatMap((line) => line.match(/^- (P-[\w-]+-\d+) · /)?.[1] ?? [])
  return new Set(ids)
}

export function countPile(outbox: string, closed: Set<string>): Pile {
  const counts: Pile = { answer: 0, question: 0, decision: 0, task: 0, report: 0, waiting: 0 }
  for (const line of lines(outbox)) {
    if (!line.startsWith('### P-')) continue
    const [id, , , type, flag] = line.slice(4).split(' · ')
    if (closed.has(id) || !pileTypes.includes(type as PileType)) continue
    counts[type as PileType]++
    if (flag === 'waiting') counts.waiting++
  }
  return counts
}

export function contextFromCache(cache: string): string | null {
  const line = plainLine(lines(cache)[1] ?? '')
  return line.match(/(?:^|│\s*)ctx (\d+k)(?:\s*│|$)/)?.[1] ?? null
}

async function readOwner(owner: Owner, focus: string, pile: Pile, dead = false): Promise<OwnerState> {
  const [tasks, cache] = await Promise.all([
    readOptional(join(owner.path, 'state', 'tasks.md')),
    readOptional(join(owner.path, 'state', '.statusline.cache'))
  ])
  const openTasks = parseTasks(tasks)
  return {
    id: owner.path, name: plainLine(owner.name), focus, pile, dead,
    tasks: openTasks.slice(0, MAX_TASKS_PER_OWNER), taskCount: openTasks.length, context: contextFromCache(cache),
    contextReset: owner.config.limits?.context?.reset ?? null,
    contextHard: owner.config.limits?.context?.hard ?? null
  }
}

export async function readTree(status: Status): Promise<TreeSnapshot> {
  const workspace = status.workspace
  const config = workspace && await readConfig(workspace).catch(() => null)
  if (!workspace || !config || config.level !== 'super') {
    return { super: null, subs: [], status, refreshedAt: Date.now() }
  }
  const [focusFile, log, owners] = await Promise.all([
    readOptional(join(workspace, 'state', 'focus.md')),
    readOptional(join(workspace, 'reports', 'pile-log.md')),
    readSubs(workspace)
  ])
  const focus = parseFocus(focusFile)
  const closed = closedPileIds(log)
  const subs = await Promise.all(owners.map(async (owner) => {
    const outbox = await readOptional(join(owner.path, 'reports', 'outbox.md'))
    const projects = [...(owner.config.projects ?? []).map((project) => plainLine(project.name)), plainLine(owner.name)]
    return readOwner(owner, focusLabel(focus, projects), countPile(outbox, closed), status.deadSubs.includes(owner.name))
  }))

  const pile = countPile('', closed)
  for (const sub of subs) {
    for (const type of [...pileTypes, 'waiting'] as const) pile[type] += sub.pile[type]
  }
  const superOwner = { path: workspace, name: config.name || basename(workspace), config }
  const root = await readOwner(superOwner, focusLabel(focus), pile)
  return { super: root, subs, status, refreshedAt: Date.now() }
}
