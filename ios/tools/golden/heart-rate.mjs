// SPDX-License-Identifier: AGPL-3.0-only
// openGym heart-rate.js and its reading and post-workout sample tests at e4a68a94.
import * as hr from '../../../reference/openGym-ref/frontend/src/lib/heart-rate.js'
import { collect, writeCases } from './cardio-fixtures.mjs'
const {cases, trace} = await collect('heart-rate', hr, {files:['heart-rate','heart-rate.samples'], includeSuite:s => ['the reading','hrFromSamples'].includes(s), imports:{'./watch-sync.js':{}},
})
for (const avg of [24.49,24.5,25,249.5,250.49,250.5]) for (const max of [25,249,250,251]) trace('sanitizeHr',{avg,max})
const start = 1700000000000
for (const step of [5000,10000,20000,20001]) for (const mode of ['time','cardio','reps']) {
  const row = {type:'dropset', drops:[{r:5}], r:10, min:0.5, sec:30, done:true, at:start+100000}
  trace('hrFromSamples',{start,end:start+300000,entries:[{id:'x',target:{mode},sets:[row]}]},Array.from({length:15},(_,i)=>[start+step*i,95+i]))
}
writeCases('heart-rate', cases)
