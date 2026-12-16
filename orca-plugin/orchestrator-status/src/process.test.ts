import { mkdirSync, mkdtempSync, rmSync, writeFileSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { assert, test } from 'orca/testing'
import { defaultBash, findWindowsGitBash, runScript, runStatusline, windowsPathEntries } from './process'

test('Windows executable lookup uses only absolute PATH directories', () => {
  assert.deepEqual(windowsPathEntries(String.raw`;.;relative;\rooted;C:relative;"C:\Path With Spaces";D:/Tools`),
    [String.raw`C:\Path With Spaces`, 'D:/Tools'])
})

test('finds Git Bash with only the environment Orca provides on Windows', () => {
  const env = { SYSTEMDRIVE: 'D:', LOCALAPPDATA: String.raw`D:\Users\Orca User\AppData\Local`, PATH: '' }
  for (const bash of [String.raw`D:\Program Files\Git\bin\bash.exe`,
    String.raw`D:\Program Files (x86)\Git\bin\bash.exe`,
    String.raw`D:\Users\Orca User\AppData\Local\Programs\Git\bin\bash.exe`]) {
    assert.equal(findWindowsGitBash(env, (path) => path === bash ? path : undefined), bash)
  }
})

test('finds Git Bash next to Git on PATH or in bin beside cmd, and skips WSL', () => {
  const tools = String.raw`C:\Developer Tools\Git`
  const wsl = String.raw`C:\Windows\System32`
  const wslBash = `${wsl}\\bash.exe`
  for (const folder of [`${tools}\\bin`, `${tools}\\cmd`]) {
    const bash = `${tools}\\bin\\bash.exe`
    const env = { PATH: `${wsl};"${folder}"` }
    const files = [wslBash, `${folder}\\git.exe`, bash]
    assert.equal(findWindowsGitBash(env, (path) => files.includes(path) ? path : undefined), bash)
  }
  assert.equal(findWindowsGitBash({ PATH: `${wsl};.` },
    (path) => path.startsWith(wsl) ? path : undefined), undefined)
  assert.equal(findWindowsGitBash({ PATH: `${tools}\\bin` },
    (path) => path.endsWith('bash.exe') ? wslBash : path), undefined)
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
