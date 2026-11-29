// SPDX-License-Identifier: AGPL-3.0-only
// openGym frontend/src/lib/bar.js @ e4a68a94
import * as bar from '../../../reference/openGym-ref/frontend/src/lib/bar.js'
import { fixture, idOf } from './loading-fixtures.mjs'
const { record, write } = fixture('bar')
for (const unit of ['kg','lb']) {
  for (const eq of [...bar.BAR_TYPES,'dumbbell','body weight','unknown']) {
    const id = idOf(eq) ?? 'no-such-id'
    for (const custom of [null,-5,0,7.5,15,35,100000]) {
      for (const own of [null,-1,0,7.5,20,35]) {
        const barDefaults = { kg: { 'trap bar': 14 }, lb: { 'trap bar': 32 } }
        if (custom != null) barDefaults[unit][eq] = custom
        const S = { unit, barDefaults, barWeights: own == null ? {} : { [id]: own } }
        record('profile', { S, eq, id }, {
          effective: bar.barWeightFor(S, id), base: bar.barTypeWeight(S, eq),
          builtIn: bar.defaultBarWeight(eq,unit), uses: bar.usesBar(id),
          has: bar.hasBarOverride(S,id), noBar: bar.isNoBar(S,id),
          picks: bar.barPicks(unit), edit: bar.withBarDefault(S,eq,own),
          reset: bar.withStandardBars(S)
        })
      }
    }
  }
  for (const total of [null,-3,0,15,20,21.2,30,62.5,65.55,100,1e10]) {
    for (const base of [null,-1,0,9,10,20,45,60]) record('split',{unit,total,base},bar.plateSplit(total,base))
  }
}
write()
