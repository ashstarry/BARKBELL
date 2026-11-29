// SPDX-License-Identifier: AGPL-3.0-only
// Source: openGym starter.js and api/coach/core/starter-plans.js, e4a68a94.
// Restricted oracle: change only the enumerable candidate universe. No scoring logic is copied.
import { EXIDX } from '../../../reference/openGym-ref/frontend/src/lib/exercises.js'
import { ALL_EQUIPMENT } from '../../../reference/openGym-ref/frontend/src/lib/equipment.js'
import { starterPlanOptions, buildStarterPlan, starterProgrammeOptions, buildStarterProgramme, substituteFor } from '../../../reference/openGym-ref/frontend/src/lib/starter.js'
import { rosterIDs,golden } from './planner-support.mjs'
const cases=[], have=new Set(rosterIDs)
const kits=[null, ALL_EQUIPMENT, [], ['dumbbell'], ['barbell','dumbbell'], ['band'], ['bench','adjustable bench','dumbbell'],
  ['cable','dumbbell','bench','leverage machine'], ['pull-up bar'], ['stability ball','barbell','bench'], ['smith machine','barbell','dumbbell']]
const grids=kits.flatMap((equipment,i)=>(i===7 ? [[],['lat-pulldown','seated-row','chest-press','shoulder-press'],['leg-press']] : [[]]).map(machines=>({equipment,machines})))
function canonical(plan) {
  if (!plan) return null
  const ids=new Map(plan.routines.map((r,i)=>[r.id,'routine-'+i]))
  return {...plan,routines:plan.routines.map(r=>({...r,id:ids.get(r.id)})),
    schedule:plan.schedule.map(slot=>({...slot,routineId:ids.get(slot.routineId)}))}
}
// Record the unmodified full-catalogue result too, to isolate the single accepted deviation.
for (const {id} of starterPlanOptions()) for (const {equipment,machines} of grids) {
  const original=canonical(buildStarterPlan(id,equipment,machines))
  cases.push({operation:'plan',id,equipment,machines,upstream:original})
}
const removed=[]
// Deviation 5: Olympic lifts stay out of the automatic replacement universe too (OPENGYM_PORT.md).
for (const [id,ex] of Object.entries(EXIDX)) if (!have.has(id) || ex.cat === 'olympic') {removed.push([id,ex]); delete EXIDX[id]}
try {
  for (const c of cases) c.expected=canonical(buildStarterPlan(c.id,c.equipment,c.machines))
  for (const {id} of starterProgrammeOptions()) {
    const {routines,programme}=buildStarterProgramme(id,'Example',42)
    const names=new Map(routines.map((r,i)=>[r.id,'routine-'+i]))
    cases.push({operation:'programme',id,expected:{...programme,id:'routine-'+routines.length,
      days:Object.fromEntries(Object.entries(programme.days).map(([day,ids])=>[day,ids.map(r=>names.get(r))]))}})
  }
  for (const id of rosterIDs) {
    for (const equipment of [[],['dumbbell'], ['band'],['barbell','bench','adjustable bench']]) {
      const taken=[id,'0662']
      const subject=EXIDX[id] ?? removed.find(([key])=>key===id)[1]
      cases.push({operation:'substitute',id,equipment,taken,expected:substituteFor(subject,equipment,new Set(taken))?.id ?? null})
    }
  }
} finally { for (const [id,ex] of removed) EXIDX[id]=ex }
golden('starter',cases)
