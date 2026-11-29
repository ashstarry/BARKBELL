// SPDX-License-Identifier: AGPL-3.0-only
// openGym forgotten-workout.js and forgotten-workout.test.js at e4a68a94.
import * as forgotten from '../../../reference/openGym-ref/frontend/src/lib/forgotten-workout.js'
import { collect, writeCases } from './cardio-fixtures.mjs'
const {cases, trace} = await collect('forgotten-workout', forgotten)
const start = 1_000_000, A = {id:'w',start,entries:[{sets:[{done:true,at:start+60000}]}]}
for (const askMin of forgotten.ASK_CHOICES) for (const graceMin of forgotten.GRACE_CHOICES) {
  const ask = start + 60_000 + askMin * 60_000
  for (const now of [ask-1,ask,ask+graceMin*60000-1,ask+graceMin*60000]) trace('decideForgotten',{A,now,askedAt:ask,prefs:{askMin,graceMin}})
}
for (const rows of [[{done:true,at:start,sec:45}], [{at:start,sides:{L:{done:true,sec:15},R:{done:true,sec:20}}}], [{done:true,at:start,min:8},{done:true,at:start+7500000,r:10}]]) trace('honestEnd',{start,entries:[{sets:rows}]},{now:start+9000000})
writeCases('forgotten-workout',cases)
