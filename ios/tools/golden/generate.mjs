// SPDX-License-Identifier: AGPL-3.0-only
// Rebuild openGym e4a68a94 resource projections and reference comparisons.
import { spawnSync } from 'node:child_process'
import { fileURLToPath } from 'node:url'
import { readFileSync } from 'node:fs'

if (process.versions.node.split('.')[0] !== '21') throw Error('Use Node v21 (reference version v21.6.0)')
const directory = fileURLToPath(new URL('.', import.meta.url))
const tranches = [
  ['plates','bar','bw-load','warmup-ramp','warmup-snap','strength-level','progression','typo-check','incline','speed'],
  ['workout-model','equipment','machine-kinds','exercise-substitutes','active-exercise-swap','starter','superset'],
  ['cardio-kind','circuit','cardio-goals','recovery','forgotten-workout','vitals','activities','heart-rate'],
  ['exercise-catalogue']
]
function run(name, flags = []) {
  const child = spawnSync(process.execPath, [...flags, name + '.mjs'], {
    cwd: directory, stdio: 'inherit', env: { ...process.env, TZ: 'UTC' }
  })
  if (child.error) throw child.error
  if (child.status !== 0) throw Error('Failed generating ' + name + ' (status ' + child.status + ')')
}
run('planner-original-tests')
for (const name of ['planner-tables','cardio-index','cardio-scripts']) run(name)
run('advanced/bundle', ['--expose-internals'])
for (const name of tranches.flat()) run(name)

let total = 0
const sizes = tranches.map(names => names.reduce((sum, name) => {
  const file = new URL('../../Packages/OpenGymCore/Tests/OpenGymCoreTests/Golden/' + name + '.json', import.meta.url)
  const records = JSON.parse(readFileSync(file))
  if (!Array.isArray(records) || !records.length) throw Error('Empty fixtures for ' + name)
  total += records.length
  return sum + records.length
}, 0))
console.log('Golden cases by tranche: ' + sizes.join(' + ') + ' = ' + total)
