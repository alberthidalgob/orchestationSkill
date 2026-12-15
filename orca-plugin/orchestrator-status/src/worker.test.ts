import { execFileSync } from 'node:child_process'
import { copyFileSync, existsSync, mkdirSync, mkdtempSync, readFileSync, realpathSync, rmSync, symlinkSync, writeFileSync } from 'node:fs'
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
  const skillLink = join(root, 'skill link')
  const scripts = join(import.meta.dirname, '../../../.claude/skills/orchestrator/scripts')
  let worker: Awaited<ReturnType<typeof mountWorker>> | undefined
  try {
    mkdirSync(join(sub, 'state'), { recursive: true })
    mkdirSync(join(workspace, 'state'))
    mkdirSync(join(skill, 'scripts'), { recursive: true })
    symlinkSync(skill, skillLink, 'junction')
    for (const script of ['statusline.sh', 'pile.sh']) {
      copyFileSync(join(scripts, script), join(skill, 'scripts', script))
    }
    writeFileSync(join(skill, 'scripts', 'quota.sh'), "printf 'claude\\tlow 92%% resets tomorrow\\n'\n")
    writeFileSync(join(workspace, '.orchestrator.json'), '{"level":"super","name":"su\\u202eper"}\r\n')
    writeFileSync(join(workspace, 'state', 'focus.md'), '- Task: 2026-11-25-login · projects: demo\r\n')
    writeFileSync(join(sub, '.orchestrator.json'), '{"level":"sub","name":"demo","projects":4}\r\n')
    writeFileSync(join(sub, 'state', 'lock.md'), '- Identity: `orca_session_id:old-id`\r\n')
    writeFileSync(join(sub, 'state', 'tasks.md'), Array.from({ length: 205 }, (_, i) =>
      `| T-${i} | Open task | demo | active |`).join('\r\n'))
    const host = mockHost({
      settings: { skillPath: skillLink },
      results: {
        'workspace.list': { truncated: false, workspaces: [
          { path: workspace, hostId: 'local', id: 'super', kind: 'folder', name: 'super', branch: null },
          { path: sub, hostId: 'local', id: 'sub', kind: 'folder', name: 'sub', branch: null }
        ] },
        'project.list': { projects: [{ path: workspace, hostId: 'local', id: 'root', kind: 'folder', name: 'super' }], truncated: false },
        'agents.list': { agents: [] }
      }
    })
    worker = await mountWorker(main, { host })
    const { status, super: rootState, subs } = await worker.request('status.tree')
    assert.equal(status.note, null, status.note ?? undefined)
    assert.equal(status.line, 'super │ ● login (demo) │ pile empty')
    assert.equal(status.stale, false)
    assert.equal(status.skill, realpathSync(skill))
    assert.deepEqual(status.deadSubs, ['demo'])
    assert.deepEqual(status.quotas, ['claude\tlow 92% resets tomorrow'])
    assert.equal(rootState?.focus, '2026-11-25-login · demo')
    assert.equal(rootState?.name, 'super')
    assert.equal(subs[0]?.focus, 'In focus: 2026-11-25-login')
    assert.equal(subs[0]?.tasks.length, 200)
    assert.equal(subs[0]?.taskCount, 205)
    assert.equal(host.callsOf('statusBar.update').length, 1)
    assert.equal(existsSync(join(workspace, 'state', '.statusline.cache')), false)
    assert.deepEqual(worker.refusals, [])
  } finally {
    await worker?.deactivate()
    rmSync(root, { recursive: true, force: true, maxRetries: 5 })
  }
})

test('asks for a workspace when Orca lists two different supers', async () => {
  const root = mkdtempSync(join(tmpdir(), 'orchestrator status '))
  let worker: Awaited<ReturnType<typeof mountWorker>> | undefined
  try {
    const workspace = join(root, 'workspace')
    const project = join(root, 'project')
    for (const path of [workspace, project]) {
      mkdirSync(path)
      writeFileSync(join(path, '.orchestrator.json'), '{"level":"super"}\n')
    }
    const host = mockHost({ results: {
      'workspace.list': { workspaces: [
        { id: 'one', name: 'one', kind: 'folder', path: workspace, hostId: 'local', branch: null }
      ], truncated: false },
      'project.list': { projects: [
        { id: 'two', name: 'two', kind: 'folder', path: project, hostId: 'local' }
      ], truncated: false }
    } })
    worker = await mountWorker(main, { host })
    const { status, super: rootState } = await worker.request('status.tree')
    assert.equal(status.note, 'Several supers found: set the workspace path')
    assert.equal(rootState, null)
  } finally {
    await worker?.deactivate()
    rmSync(root, { recursive: true, force: true })
  }
})
