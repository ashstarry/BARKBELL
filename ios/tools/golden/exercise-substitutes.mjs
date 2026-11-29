// SPDX-License-Identifier: AGPL-3.0-only
// Source: openGym exercise-substitutes.js and its upstream tests at e4a68a94.
import { EXIDX, EXDB } from '../../../reference/openGym-ref/frontend/src/lib/exercises.js'
import { eqAvailable } from '../../../reference/openGym-ref/frontend/src/lib/equipment.js'
import { suggestedSubstitutes, relatedSubstitutes } from '../../../reference/openGym-ref/frontend/src/lib/exercise-substitutes.js'
import { golden,rosterIDs } from './planner-support.mjs'
const roster = new Set(rosterIDs), cases=[]
const pools=[rosterIDs, [...rosterIDs].reverse(),rosterIDs.filter(id=>eqAvailable(['dumbbell'],EXIDX[id])),
  ['0025','0308','0405','0289','0662'],['0662','0289','0748','0576']]
for (let i=0;i<pools.length;i++) {
  const pool=pools[i].map(id=>EXIDX[id]).filter(e=>roster.has(e.id))
  for (const id of rosterIDs) {
    const ex = EXIDX[id]
    cases.push({pool:i,id,suggested:suggestedSubstitutes(pool,ex).map(e=>e.id),related:relatedSubstitutes(pool,ex).map(e=>e.id)})
  }
}
// Imported workouts can name exercises without BARKBELL artwork. They are valid search
// subjects; only the supplied roster can provide a replacement.
const candidates = rosterIDs.map(id=>EXIDX[id])
for(const ex of EXDB) {
  const subject={target:ex.tg, mainMuscle:ex.mg ?? '', secondaryMuscles:ex.sm ?? [], category:ex.cat ?? ''}
  cases.push({pool:0,id:ex.id,subject,suggested:suggestedSubstitutes(candidates,ex).map(e=>e.id),
    related:relatedSubstitutes(candidates,ex).map(e=>e.id)})
}
golden('exercise-substitutes',cases)
