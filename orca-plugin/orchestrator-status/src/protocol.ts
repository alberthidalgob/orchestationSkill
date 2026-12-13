export type Status = {
  workspace: string | null
  line: string
  note: string | null
  stale: boolean
  deadSubs: string[]
  quotas: string[]
  refreshedAt: number | null
}

declare module 'orca' {
  interface PluginRequests {
    'status.get': { output: Status }
  }
  interface PluginPanelEvents {
    'status.changed': Status
  }
}
