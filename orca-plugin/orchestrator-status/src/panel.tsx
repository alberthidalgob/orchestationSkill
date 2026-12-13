import { atom, plugin, read, set, Stack, Text, type PanelContext } from 'orca'
import type { Status } from './protocol'

const status = atom<Status | null>(null)
const error = atom('')

export function setup(ctx: PanelContext): void {
  ctx.subscriptions.push(plugin.on('status.changed', (value) => set(status, value)))
  void plugin.request('status.get', undefined, { signal: ctx.signal }).then(
    (value) => set(status, value),
    (reason) => { if (!ctx.signal.aborted) set(error, reason.message) }
  )
}

export default function Panel() {
  const value = read(status)
  return (
    <Stack gap="sm">
      <Text>{value?.line ?? (read(error) || 'Reading orchestrator status…')}</Text>
      {value?.note && <Text muted>{value.note}</Text>}
    </Stack>
  )
}
