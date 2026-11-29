// SPDX-License-Identifier: AGPL-3.0-only
// openGym frontend/src/lib loading modules @ e4a68a94
import { writeFileSync } from 'node:fs'
import { execFileSync } from 'node:child_process'
import { fileURLToPath } from 'node:url'
import { EXDB } from '../../../reference/openGym-ref/frontend/src/lib/exercises-data.js'

export function fixture(module) {
  const cases = []
  return {
    record(operation, input, expected) { cases.push(structuredClone({ operation, input, expected })) },
    write() {
      const script = fileURLToPath(new URL('loading-original.mjs', import.meta.url))
      const original = execFileSync(process.execPath, [script, module], {
        encoding: 'utf8', stdio: ['ignore', 'pipe', 'inherit'], maxBuffer: 32 * 1024 * 1024
      })
      cases.push(...JSON.parse(original))
      const url = new URL('../../Packages/OpenGymCore/Tests/OpenGymCoreTests/Golden/' + module + '.json', import.meta.url)
      writeFileSync(url, JSON.stringify(cases) + '\n')
      console.log(module, cases.length)
    }
  }
}
// Supply only the canonical metadata needed by a native calculation. The Swift side
// never receives the original function's classification as part of its inputs.
export const movement = id => {
  const { n, bp, eq, cat } = EXDB.find(ex => ex.id === id) ?? {}
  return { id, n, bp, eq, cat }
}
export const idOf = eq => EXDB.find(ex => ex.eq === eq)?.id
