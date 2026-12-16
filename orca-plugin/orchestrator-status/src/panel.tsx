import { atom, Badge, Button, plugin, read, RelativeTime, Row, set, Stack, Text, Tree,
  type PanelContext, type TreeItem } from 'orca'
import type { OwnerState, Pile, Status, TreeSnapshot } from './protocol'

const snapshot = atom<TreeSnapshot | null>(null)
const polledStatus = atom<Status | null>(null)
const loading = atom(false)
const error = atom('')

async function refresh(signal?: AbortSignal): Promise<void> {
  if (read(loading)) return
  set(loading, true)
  try {
    set(snapshot, await plugin.request('status.tree', undefined, { signal }))
    set(error, '')
  } catch (reason) {
    if (!signal?.aborted) set(error, reason instanceof Error ? reason.message : String(reason))
  } finally {
    if (!signal?.aborted) set(loading, false)
  }
}

export function setup(ctx: PanelContext): void {
  ctx.subscriptions.push(plugin.on('status.changed', (status) => {
    set(polledStatus, status)
    void refresh(ctx.signal)
  }))
  void refresh(ctx.signal)
}

function pileLabel(pile: Pile): string {
  const entries = [
    [pile.answer, 'answer', 'answers'], [pile.question, 'question', 'questions'],
    [pile.decision, 'decision', 'decisions'], [pile.task, 'task', 'tasks'],
    [pile.report, 'report', 'reports'], [pile.waiting, 'waiting', 'waiting']
  ] as const
  return entries.filter(([count]) => count > 0)
    .map(([count, singular, plural]) => `${count} ${count === 1 ? singular : plural}`).join(' · ') || 'Empty'
}

function ownerItem(owner: OwnerState, role: 'Super' | 'Sub'): TreeItem {
  const key = owner.id
  const tasks: TreeItem[] = owner.tasks.map((task) => ({
    key: `${key}/tasks/${task.id}`, label: task.title,
    description: [task.id, task.projects, task.status].filter(Boolean).join(' · ')
  }))
  const hiddenTasks = owner.taskCount - owner.tasks.length
  if (hiddenTasks > 0) tasks.push({ key: `${key}/more-tasks`, label: `and ${hiddenTasks} more` })
  const children: TreeItem[] = [
    { key: `${key}/focus`, label: 'Focus', description: owner.focus, icon: 'flag' },
    { key: `${key}/pile`, label: 'Pile', description: pileLabel(owner.pile), icon: 'layers' },
    {
      key: `${key}/tasks`, label: 'Open tasks', description: String(owner.taskCount), icon: 'file-text', children: tasks
    }
  ]
  const context = [
    owner.context && `${owner.context} tokens at last capture`,
    owner.contextReset !== null && `Reset at ${owner.contextReset.toLocaleString()}`,
    owner.contextHard !== null && `Hard limit ${owner.contextHard.toLocaleString()}`
  ].filter(Boolean).join(' · ')
  if (context) children.push({ key: `${key}/context`, label: 'Context', description: context, icon: 'gauge' })

  return {
    key, label: `${role} · ${owner.name}`, icon: owner.dead ? 'error' : 'agent',
    description: owner.dead ? `${owner.focus} · Session gone` : owner.focus,
    children
  }
}

export default function Panel() {
  const data = read(snapshot)
  const status = read(polledStatus) ?? data?.status
  const requestError = read(error)
  const root = data?.super ? ownerItem(data.super, 'Super') : null
  if (root && data) {
    const quotas = data.status.quotas.filter((quota) => /^\S+\t(?:ok|low) /.test(quota))
    const limits = quotas.map((quota) => {
      const [provider, value] = quota.split('\t', 2)
      return { key: `${root.key}/usage/${provider}`, label: provider, description: value }
    })
    root.children = [
      ...(root.children ?? []),
      ...(limits.length ? [{ key: `${root.key}/usage`, label: 'Usage limits', icon: 'gauge' as const, children: limits }] : []),
      ...data.subs.map((sub) => ownerItem(sub, 'Sub'))
    ]
  }

  return (
    <Stack gap="sm">
      <Stack gap="xs">
        <Row justify="between" align="center" wrap>
          <Row align="center" gap="xs">
            {root && data && <Text size="xs" muted>Refreshed</Text>}
            {root && data && <RelativeTime at={data.refreshedAt} format="short" />}
            {status?.stale && <Badge tone="danger">{status.refreshedAt === null ? 'Error' : 'Stale status'}</Badge>}
          </Row>
          <Button size="sm" variant="outline" icon="refresh" disabled={read(loading)} onPress={() => refresh()}>Refresh</Button>
        </Row>
        {status?.note && <Text tone="danger">{status.note}</Text>}
        {status?.skill && <Text size="xs" muted>Skill folder: {status.skill}</Text>}
      </Stack>
      {requestError && <Text tone="danger">{requestError}</Text>}
      {root && <Tree label="Orchestrator tree" items={[root]} defaultExpanded={[root.key]} maxHeight="none" />}
      {!root && !requestError && <Text>{status?.line ?? 'Reading orchestrator status…'}</Text>}
    </Stack>
  )
}
