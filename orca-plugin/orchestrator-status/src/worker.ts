import { isAbsolute, join } from 'node:path'
import type { OrcaWorkerApi } from 'orca/worker'
import { defaultBash, expandHome, openPanel, runScript, runStatusline } from './process'
import type { Status } from './protocol'
import { plainLine, shorten, statusTone } from './status'
import { readTree } from './tree'
import { deadSubNames, discoverSuper, localPath, readConfig, readSubs } from './workspace'

const EMPTY: Status = {
  workspace: null,
  line: 'Orchestrator: set the workspace',
  note: null,
  stale: false,
  deadSubs: [],
  quotas: [],
  refreshedAt: null
}

let stopPolling: (() => void) | undefined

export default function activate(orca: OrcaWorkerApi): void {
  let stopped = false
  let timer: ReturnType<typeof setTimeout> | undefined
  let current = EMPTY
  let running: Promise<Status> | undefined
  let interval = 5000

  stopPolling = () => {
    stopped = true
    clearTimeout(timer)
  }

  async function poll(): Promise<Status> {
    const started = Date.now()
    let workspace = current.workspace
    try {
      const { settings } = await orca.host.call('settings.get')
      const configured = expandHome(typeof settings.workspacePath === 'string' ? settings.workspacePath.trim() : '')
      const bash = expandHome(typeof settings.bashPath === 'string' ? settings.bashPath.trim() : '') || defaultBash()
      const skill = expandHome(typeof settings.skillPath === 'string' && settings.skillPath.trim()
        ? settings.skillPath.trim() : '~/.claude/skills/orchestrator')
      const seconds = Number(settings.pollSeconds ?? 5)
      interval = Number.isFinite(seconds) ? Math.min(300, Math.max(1, seconds)) * 1000 : 5000

      const inventory = await orca.host.call('workspace.list').catch((error) => {
        if (!configured) throw error
        return { workspaces: [] }
      })
      workspace = configured || await discoverSuper(inventory.workspaces.filter(localPath).map((ws) => ws.path))
      if (!workspace && orca.host.has('project.list')) {
        const { projects } = await orca.host.call('project.list')
        workspace = await discoverSuper(projects.filter(localPath).map((project) => project.path))
      }

      if (!workspace) {
        current = EMPTY
      } else {
        if (!isAbsolute(workspace) || (await readConfig(workspace))?.level !== 'super') {
          throw new Error('Set the workspace to the super folder containing .orchestrator.json')
        }
        if (!isAbsolute(skill)) throw new Error('Set the skill folder to an absolute path')
        const [statusline, quota, liveness] = await Promise.allSettled([
          runStatusline(bash, skill, workspace),
          runScript(bash, join(skill, 'scripts', 'quota.sh'), '--all', workspace),
          readSubs(workspace).then((subs) => deadSubNames(orca.host, subs, inventory.workspaces))
        ])
        if (statusline.status === 'rejected') throw statusline.reason
        const line = plainLine(statusline.value)
        if (!line) throw new Error('statusline.sh returned no status')
        current = {
          workspace, line, note: null, stale: false,
          deadSubs: liveness.status === 'fulfilled' ? liveness.value : [],
          quotas: quota.status === 'fulfilled' ? quota.value.replace(/\r/g, '').trim().split('\n').filter(Boolean) : [],
          refreshedAt: Date.now()
        }
      }
    } catch (error) {
      const previous = current.workspace === workspace && current.refreshedAt !== null ? current : null
      current = {
        ...(previous ?? EMPTY),
        workspace,
        line: previous?.line ?? 'Orchestrator: status unavailable',
        note: plainLine(error instanceof Error ? error.message : String(error)),
        stale: true
      }
    }

    if (!stopped) {
      const nearLimit = current.quotas.some((quota) => /^\S+\tlow /.test(quota))
      const details = [current.line]
      if (current.note) details.push(`${current.refreshedAt === null ? 'Error' : 'Stale'}: ${current.note}`)
      if (current.deadSubs.length) details.push(`Sub session gone: ${current.deadSubs.join(', ')}`)
      if (nearLimit) details.push('Usage limit near')
      await orca.host.call('statusBar.update', {
        id: 'status', text: shorten(current.line), tooltip: details.join('\n'), visible: true,
        tone: statusTone(current.line, nearLimit, current.deadSubs, current.stale)
      }).catch((error) => orca.log(`Orchestrator status bar: ${error.message}`))
      if (!stopped) {
        orca.panels.post('status.changed', current)
        timer = setTimeout(tick, Math.max(0, interval - (Date.now() - started)))
      }
    }
    return current
  }

  function tick(): void {
    running = poll()
  }

  orca.commands.register('orchestrator-status.open', (_args, { signal }) => openPanel(signal))
  orca.panels.handle('status.tree', async () => readTree(await (running ?? current)))
  tick()
}

export function deactivate(): void {
  stopPolling?.()
  stopPolling = undefined
}
