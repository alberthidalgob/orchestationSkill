import { mkdirSync, mkdtempSync, rmSync, writeFileSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { assert, test } from 'orca/testing'
import { defaultBash, runScript, runStatusline, windowsPathEntries } from './process'

test('Windows executable lookup uses only absolute PATH directories', () => {
  assert.deepEqual(windowsPathEntries(String.raw`;.;relative;\rooted;C:relative;"C:\Path With Spaces";D:/Tools`),
    [String.raw`C:\Path With Spaces`, 'D:/Tools'])
})

test('checks the skill version before starting the statusline', async () => {
  const root = mkdtempSync(join(tmpdir(), 'orchestrator status '))
  try {
    mkdirSync(join(root, 'scripts'))
    writeFileSync(join(root, 'scripts', 'statusline.sh'), 'exit 0\n')
    await assert.rejects(runStatusline('unused', root, root), /Skill version check failed/)
  } finally {
    rmSync(root, { recursive: true, force: true })
  }
})

test('the command deadline applies while a shell or its child keeps stdout open', async () => {
  const root = mkdtempSync(join(tmpdir(), 'orchestrator status '))
  try {
    const script = join(root, 'statusline.sh')
    writeFileSync(script, process.platform === 'win32' ? 'sleep 8\n' : 'sleep 8 &\n')
    const started = Date.now()
    await assert.rejects(runScript(defaultBash(), script), /timed out/)
    assert.ok(Date.now() - started < 6500)
  } finally {
    rmSync(root, { recursive: true, force: true })
  }
})
