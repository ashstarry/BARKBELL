// SPDX-License-Identifier: AGPL-3.0-only
// Source: openGym machine-kinds.js and machine-kinds.test.js at e4a68a94.
import * as m from '../../../reference/openGym-ref/frontend/src/lib/machine-kinds.js'
import { EXIDX } from '../../../reference/openGym-ref/frontend/src/lib/exercises.js'
import { rosterIDs,golden } from './planner-support.mjs'
const cases=[]
for (const id of rosterIDs) cases.push({op:'classify',id,value:m.machineKindOf(EXIDX[id])})
for (const q of ['', '  LP ', 'zzz', '45 degree','hack','pendulum','gravitron','pec deck', ...m.MACHINE_KINDS.flatMap(k=>k.aliases)])
  cases.push({op:'search',q,value:m.searchKinds(q).map(k=>k.id)})
const selections=[[],['nope','smith','smith','leg-press'],...m.KIND_IDS.map(id=>[id]),m.KIND_IDS]
for (const equipment of [[],['dumbbell'],...m.MACHINE_EQ.map(e=>[e]),m.MACHINE_EQ]) for (const machines of selections) {
  const p={id:'gym',name:'Gym',equipment,machines}
  cases.push({op:'fields',equipment,machines,clean:m.profileMachines(p),covered:m.kindsForEquipment(equipment),
    available:m.machinesOf(p),summary:m.machinesSummary(p),fields:m.machineFields(equipment,machines),
    removed:m.withoutKind(p,'leg-press'),removable:m.removableKind(p,EXIDX['2267'])})
}
golden('machine-kinds',cases)
