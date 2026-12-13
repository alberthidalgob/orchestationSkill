import { defineCheck } from 'orca/testing'

export default defineCheck({
  unconfigured: { results: {
    'workspace.list': { workspaces: [], truncated: false },
    'project.list': { projects: [], truncated: false }
  } }
})
