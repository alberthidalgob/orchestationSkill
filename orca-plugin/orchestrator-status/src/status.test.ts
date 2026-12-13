import { assert, test } from 'orca/testing'
import { plainLine, shorten, statusTone } from './status'

test('strips color and carriage returns and keeps the first nonempty line', () => {
  assert.equal(plainLine('\r\n\x1b[38;5;203msuper\x1b[0m │ pile empty\r\nextra'), 'super │ pile empty')
})

test('shortens at a character boundary', () => {
  assert.equal(shorten('Orca', 4), 'Orca')
  assert.equal(shorten('🐋 test', 3), '🐋…')
})

test('uses the pile count and limits for warnings and gives errors priority', () => {
  assert.equal(statusTone('super │ ● waiting │ pile empty', false, []), 'neutral')
  assert.equal(statusTone('super │ pile: 2 questions (1 waiting) │ off: A', false, []), 'warning')
  assert.equal(statusTone('super │ pile empty', true, []), 'warning')
  assert.equal(statusTone('super │ pile empty', true, ['sub A']), 'danger')
  assert.equal(statusTone('super │ pile empty', false, [], true), 'danger')
})
