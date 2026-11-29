// SPDX-License-Identifier: AGPL-3.0-only
// Execute the e4a68a94 weekly-plan suites before changing the candidate universe for BARKBELL goldens.
import { register } from 'node:module'
import { cases, finishRegistration } from './advanced/assertions.mjs'

// This non-module name selects only the Vitest and import.meta.env adapters in the shared Node hook.
register('./advanced/loader.mjs', {parentURL: import.meta.url, data: {target: ''}})
const files = ['equipment','equipment-extra','equipment.kit','equipment.bench146','machine-kinds','machine-kinds.sync',
               'starter','starter.away','active-exercise-swap','exercise-substitutes']
const lib = new URL('../../../reference/openGym-ref/frontend/src/lib/', import.meta.url)
for (const name of files) await import(new URL(name + '.test.js', lib))
await finishRegistration()
for (const test of cases) {
  try { await test.run() } catch (e) { throw Error(test.name, {cause:e}) }
}
console.log('Planner: ' + cases.length + ' unrestricted upstream tests passed (' + files.length + ' files)')
