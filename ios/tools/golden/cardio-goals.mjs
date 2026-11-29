// SPDX-License-Identifier: AGPL-3.0-only
// openGym cardio-goals.js and cardio-goals.test.js at e4a68a94.
import * as goals from '../../../reference/openGym-ref/frontend/src/lib/cardio-goals.js'
import { collect, writeCases } from './cardio-fixtures.mjs'
const {cases, trace} = await collect('cardio-goals', goals)
for (const kind of goals.CARDIO_KINDS) for (const unit of goals.GOAL_UNITS) for (const v of [-1,0,0.001,1,goals.GOAL_MAX[unit],goals.GOAL_MAX[unit]+1]) trace('readGoal',{kind,unit,v})
for (const id of ['0685','0025','bogus']) trace('entryCardio',{id, sets:[{min:10,done:true,speed:8},{sec:60,m:20,done:true},{min:20,warmup:true,done:true},{km:2,sides:{L:{done:true},R:{done:false}}}]})
writeCases('cardio-goals',cases)
