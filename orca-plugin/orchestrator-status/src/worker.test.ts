import { execFileSync } from 'node:child_process'
import { copyFileSync, existsSync, mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { assert, mockHost, mountWorker, test } from 'orca/testing'
import * as main from './worker'

test('the Node worker can read files and run a process', () => {
  const manifest = JSON.parse(readFileSync(join(import.meta.dirname, '../orca-plugin.json'), 'utf8'))
  assert.equal(manifest.execution, 'trusted-worker')
  assert.equal(execFileSync(process.execPath, ['-p', '40 + 2'], { encoding: 'utf8' }).trim(), '42')
})

test('discovers the super, reads the real statusline without caching and detects a gone sub', async () => {
  const root = mkdtempSync(join(tmpdir(), 'orchestrator status '))
  const workspace = join(root, 'super folder')
  const sub = join(workspace, 'subs', 'sub folder')
  const skill = join(root, 'skill folder')
  const scripts = join(import.meta.dirname, '../../../.claude/skills/orchestrator/scripts')
  let worker: Awaited<ReturnType<typeof mountWorker>> | undefined
  try {
    mkdirSync(join(sub, 'state'), { recursive: true })
    mkdirSync(join(workspace, 'state'))
    mkdirSync(join(skill, 'scripts'), { recursive: true })
    for (const script of ['statusline.sh', 'pile.sh']) {
      copyFileSync(join(scripts, script), join(skill, 'scripts', script))
    }
    writeFileSync(join(skill, 'scripts', 'quota.sh'), "printf 'claude\\tlow 92%% resets tomorrow\\n'\n")
    writeFileSync(join(workspace, '.orchestrator.json'), '{"level":"super"}\r\n')
    writeFileSync(join(workspace, 'state', 'focus.md'), '- Task: 2026-11-25-login · projects: demo\r\n')
    writeFileSync(join(sub, '.orchestrator.json'), '{"level":"sub","name":"demo"}\r\n')
    writeFileSync(join(sub, 'state', 'lock.md'), '- Identity: `orca_session_id:old-id`\r\n')
    const host = mockHost({
      settings: { skillPath: skill },
      results: {
        'workspace.list': { truncated: false, workspaces: [
          { path: workspace, hostId: 'local', id: 'super', kind: 'folder', name: 'super', branch: null },
          { path: sub, hostId: 'local', id: 'sub', kind: 'folder', name: 'sub', branch: null }
        ] },
        'agents.list': { agents: [] }
      }
    })
    worker = await mountWorker(main, { host })
    const { status, super: rootState, subs } = await worker.request('status.tree')
    assert.equal(status.note, null)
    assert.equal(status.line, 'super │ ● login (demo) │ pile empty')
    assert.equal(status.stale, false)
    assert.deepEqual(status.deadSubs, ['demo'])
    assert.deepEqual(status.quotas, ['claude\tlow 92% resets tomorrow'])
    assert.equal(rootState?.focus, '2026-11-25-login · demo')
    assert.equal(subs[0]?.focus, 'In focus: 2026-11-25-login')
    assert.equal(host.callsOf('statusBar.update').length, 1)
    assert.equal(existsSync(join(workspace, 'state', '.statusline.cache')), false)
    assert.deepEqual(worker.refusals, [])
  } finally {
    await worker?.deactivate()
    rmSync(root, { recursive: true, force: true })
  }
})
