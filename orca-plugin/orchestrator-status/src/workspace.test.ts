import { mkdirSync, mkdtempSync, rmSync, symlinkSync, writeFileSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { assert, test } from 'orca/testing'
import { readConfig, readOptional, readSubs } from './workspace'

test('skips linked subs and validates config fields without dropping the sub', async () => {
  const root = mkdtempSync(join(tmpdir(), 'orchestrator status '))
  try {
    const subs = join(root, 'subs')
    const target = join(root, 'target')
    const first = join(subs, 'alpha')
    const second = join(subs, 'bravo')
    for (const path of [first, second, target]) mkdirSync(path, { recursive: true })
    writeFileSync(join(first, '.orchestrator.json'), '\uFEFF{"level":"sub","name":5,"projects":{},"limits":{"context":{"reset":2,"hard":1e999}}}\r\n')
    writeFileSync(join(second, '.orchestrator.json'), '{"level":"sub","name":"Charlie","projects":[{"name":"demo","ignored":1},5,null,{}],"extra":true}\n')
    writeFileSync(join(target, '.orchestrator.json'), '{"level":"sub","name":"linked"}\n')
    symlinkSync(target, join(subs, 'link'), 'junction')
    assert.deepEqual((await readSubs(root)).map((sub) => sub.name), ['alpha', 'Charlie'])
    assert.deepEqual(await readConfig(first), { level: 'sub', limits: { context: { reset: 2 } } })
    assert.deepEqual(await readConfig(second), { level: 'sub', name: 'Charlie', projects: [{ name: 'demo' }] })
  } finally {
    rmSync(root, { recursive: true, force: true })
  }
})

test('reads only regular workspace files no bigger than 1 MiB', async () => {
  const dir = mkdtempSync(join(tmpdir(), 'orchestrator status '))
  try {
    const file = join(dir, 'tasks.md')
    assert.equal(await readOptional(dir), '')
    assert.equal(await readOptional(file), '')
    writeFileSync(file, 'a'.repeat(1024 * 1024))
    assert.equal((await readOptional(file)).length, 1024 * 1024)
    writeFileSync(file, 'a'.repeat(1024 * 1024 + 1))
    assert.equal(await readOptional(file), '')
  } finally {
    rmSync(dir, { recursive: true, force: true })
  }
})
