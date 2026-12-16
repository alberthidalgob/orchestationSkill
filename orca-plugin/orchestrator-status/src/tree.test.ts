import { assert, test } from 'orca/testing'
import { closedPileIds, contextFromCache, countPile, focusLabel, parseFocus, parseTasks } from './tree'

test('reads task, project and setup focus and matches sub projects case-insensitively', () => {
  const focus = parseFocus('# Focus\r\n- Task: `2026-11-25-login` · Projects: demo, docs · since noon\r\n')
  assert.equal(focusLabel(focus), '2026-11-25-login · demo, docs')
  assert.equal(focusLabel(focus, ['DEMO']), 'In focus: 2026-11-25-login')
  assert.equal(focusLabel(focus, ['tests']), 'Out of focus')
  assert.equal(focusLabel(parseFocus('- Project: api · since noon'), ['api']), 'In focus: api (no task)')
  assert.equal(focusLabel(parseFocus('- Setup: since noon'), ['api']), 'Setup')
  assert.equal(focusLabel(parseFocus('- Task: bad task')), 'Focus file unreadable')
  assert.equal(focusLabel(parseFocus('# Focus\n')), 'No focus')
})

test('reads open task rows including older IDs and ignores closed tasks', () => {
  const tasks = parseTasks('| ID | Title | Projects | Status |\r\n|----|----|----|----|\r\n' +
    '| 2026-11-25-login | Log in | A, B | active |\r\n| T-3 | Old task | B | blocked |\r\n' +
    '| T-4 | Closed task | B | closed yesterday |\r\n')
  assert.deepEqual(tasks, [
    { id: '2026-11-25-login', title: 'Log in', projects: 'A, B', status: 'active' },
    { id: 'T-3', title: 'Old task', projects: 'B', status: 'blocked' }
  ])
})

test('cleans task fields and the focus label before display', () => {
  const [task] = parseTasks('| T-1\x00 | \x1b[34mTit\u202ele\x1b[0m | P\x9b0m | act\x07ive |')
  assert.deepEqual(task, { id: 'T-1', title: 'Title', projects: 'P', status: 'active' })
  assert.equal(focusLabel(parseFocus('- Project: api\u2067')), 'api (no task)')
})

test('counts open pile headers and waiting flags, ignoring closed entries and bodies', () => {
  const closed = closedPileIds('- P-demo-001 · time · resolved\r\n')
  const counts = countPile([
    '### P-demo-001 · time · login · decision · waiting',
    '### P-demo-002 · time · login · question · waiting',
    '    ### P-demo-003 · time · login · question · waiting',
    '### P-demo-004 · time · login · report · -'
  ].join('\r\n'), closed)
  assert.deepEqual(counts, { answer: 0, question: 1, decision: 0, task: 0, report: 1, waiting: 1 })
})

test('reads context from the terminal statusline cache when present', () => {
  assert.equal(contextFromCache('1234 567\r\nsuper │ \x1b[38;5;221mctx 124k\x1b[0m\r\n'), '124k')
  assert.equal(contextFromCache('1234 567\nsuper │ pile empty\n'), null)
})
