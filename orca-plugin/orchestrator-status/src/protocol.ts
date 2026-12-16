export type Status = {
  workspace: string | null
  skill: string | null
  line: string
  note: string | null
  stale: boolean
  deadSubs: string[]
  quotas: string[]
  refreshedAt: number | null
}

export type OpenTask = { id: string; title: string; projects: string; status: string }
export type Pile = Record<'answer' | 'question' | 'decision' | 'task' | 'report' | 'waiting', number>
export type OwnerState = {
  id: string
  name: string
  focus: string
  tasks: OpenTask[]
  taskCount: number
  pile: Pile
  context: string | null
  contextReset: number | null
  contextHard: number | null
  dead: boolean
}
export type TreeSnapshot = {
  super: OwnerState | null
  subs: OwnerState[]
  status: Status
  refreshedAt: number
}

declare module 'orca' {
  interface PluginRequests {
    'status.tree': { output: TreeSnapshot }
  }
  interface PluginPanelEvents {
    'status.changed': Status
  }
}
