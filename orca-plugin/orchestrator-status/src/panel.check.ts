import { defineCheck } from 'orca/testing'
import type { TreeSnapshot } from './protocol'

const pile = { answer: 0, question: 1, decision: 0, task: 0, report: 0, waiting: 1 }
const task = { id: '2026-11-25-login', title: 'Update login', projects: 'auth', status: 'active' }
const example: TreeSnapshot = {
  super: {
    id: 'super', name: 'orchestrator', focus: `${task.id} · auth`, tasks: [task], taskCount: 1, pile, context: '84k',
    contextReset: 120000, contextHard: 160000, dead: false
  },
  subs: [
    { id: 'auth', name: 'auth', focus: `In focus: ${task.id}`, tasks: [task], taskCount: 1, pile, context: '61k',
      contextReset: 120000, contextHard: 160000, dead: false },
    { id: 'docs', name: 'docs', focus: 'Out of focus', tasks: [], taskCount: 0,
      pile: { ...pile, question: 0, waiting: 0 }, context: null, contextReset: null, contextHard: null, dead: true }
  ],
  status: {
    workspace: 'super', skill: '/skills/orchestrator', line: 'super │ ● login (auth) │ pile: 1 question (1 waiting)',
    note: null, stale: false, deadSubs: ['docs'], quotas: ['claude\tlow 92% resets tomorrow'], refreshedAt: Date.now()
  },
  refreshedAt: Date.now()
}

const emptyInventory = {
  'workspace.list': { workspaces: [], truncated: false },
  'project.list': { projects: [], truncated: false }
}

export default defineCheck({
  unconfigured: { results: emptyInventory },
  active: { results: emptyInventory, requests: { 'status.tree': example } }
})
