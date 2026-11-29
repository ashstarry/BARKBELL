// SPDX-License-Identifier: AGPL-3.0-only
// Shared I/O for comparisons to openGym e4a68a94. All paths are relative to this file.
import { readFileSync, writeFileSync } from 'node:fs'
export const root = new URL('../../../', import.meta.url)
export const read = path => JSON.parse(readFileSync(new URL(path, root), 'utf8'))
export const rawRoster = read('prototypes-and-scripts/art_v1/exercise_list.json')
export const rosterIDs = rawRoster.map(row => row.opengym_id)
export const golden = (name, records) => {
  writeFileSync(new URL('ios/Packages/OpenGymCore/Tests/OpenGymCoreTests/Golden/' + name + '.json', root), JSON.stringify(records) + '\n')
  console.log(name, records.length, 'cases')
}
export const resource = (name, value) => writeFileSync(new URL('ios/Packages/OpenGymCore/Sources/OpenGymCore/Resources/' + name + '.json', root), JSON.stringify(value) + '\n')
