import { assert, mockHost, mount, test } from 'orca/testing'
import * as panel from './panel'
import type { Status } from './protocol'

test('shows the status reason in the header when the tree request fails', async () => {
  const status: Status = {
    line: 'Orchestrator: status unavailable', note: 'Git Bash unavailable. Set the Bash path.',
    workspace: null, skill: null, stale: true, deadSubs: [], quotas: [], refreshedAt: null
  }
  const host = mockHost({ requests: { 'status.tree': () => { throw new Error('Tree read failed') } } })
  const mounted = await mount(panel, { host })
  try {
    await mounted.post('status.changed', status)
    assert.ok(mounted.find({ text: status.note! }))
    assert.ok(mounted.find({ text: 'Tree read failed' }))
    assert.deepEqual(mounted.errors, [])
  } finally {
    await mounted.unmount()
  }
})
