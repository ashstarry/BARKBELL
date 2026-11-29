// SPDX-License-Identifier: AGPL-3.0-only
// Source: openGym active-exercise-swap.js and corresponding tests at e4a68a94.
import { swapActiveExercise } from '../../../reference/openGym-ref/frontend/src/lib/active-exercise-swap.js'
import { golden } from './planner-support.mjs'
const cases = []
const replacement = { id:'0289',target:{mode:'reps',sets:2,reps:8,weight:32.5,note:'Keep elbows tucked.',intensifier:{type:'dropset',count:1,pct:20}},
  sets:[{w:32.5,r:8,done:false},{w:32.5,r:8,done:false}] }
for (const grouped of [false,true]) for (const done of [false,true]) for (const confirm of [false,true]) {
  for (const disposition of [undefined,'keep','detach']) for (const index of [-1,0,1,2,5]) {
    const base = {id:'0025', target:{mode:'reps',sets:1,reps:5,weight:40},sets:[{w:42.5,r:7,done,rir:1}],
      ...(grouped && {sg:'pair'}), rid:'routine', plan:[], planned:true, carried:{}, occurrenceId:'second',provenance:{routineIndex:4} }
    const active = {cur:1,entries:[{...base,occurrenceId:'first'},base,{...base,id:'0027'}, {id:'0334'}, {...base,id:'0047'}]}
    const expected = structuredClone(active)
    const result = swapActiveExercise(expected,index,replacement,{loggedConfirmed:confirm,groupDisposition:disposition})
    cases.push({active,index,replacement,confirm,disposition,result,expected})
  }
}
// TASK-001 deviation. Ask the upstream logged-occurrence path for both dispositions,
// then restore the original unchecked parent on the preserved occurrence.
for (const side of ['L','R']) for (const grouped of [false,true]) for (const confirm of [false,true]) {
  for (const disposition of [undefined,'keep','detach']) {
    const limb = key => ({w:25,r:6,done:key === side})
    const row = {w:25,r:12,done:false,sides:{L:limb('L'),R:limb('R')}}
    const active = {cur:0,entries:[{id:'0025',sets:[row],...(grouped && {sg:'pair'})},
                                   {id:'0334',...(grouped && {sg:'pair'})}]}
    const expected = structuredClone(active)
    expected.entries[0].sets[0].done = true
    const result = swapActiveExercise(expected,0,replacement,{loggedConfirmed:confirm,groupDisposition:disposition})
    expected.entries[0].sets[0].done = false
    cases.push({active,index:0,replacement,confirm,disposition,result,expected})
  }
}
golden('active-exercise-swap',cases)
