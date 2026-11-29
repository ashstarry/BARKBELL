// SPDX-License-Identifier: AGPL-3.0-only
// Source: openGym equipment.js and equipment{,.kit,.bench146,-extra}.test.js at e4a68a94.
import * as eq from '../../../reference/openGym-ref/frontend/src/lib/equipment.js'
import { EXIDX, EXDB } from '../../../reference/openGym-ref/frontend/src/lib/exercises.js'
import { rosterIDs,golden } from './planner-support.mjs'
const cases=[],exs=rosterIDs.map(id=>EXIDX[id])
for (const id of ['0499','0308','0375','4318','4465','5394','10438']) exs.push(EXIDX[id])
for (const extra of [{eq:'custom',n:'my bench thing'},{eq:'barbell',n:'my row'},{eq:'assisted',mk:'none'},
  {eq:'body weight',n:'incline wall push-up'},{eq:'leverage machine',n:'lever incline chest press'},
  {eq:'dumbbell',n:'dumbbell incline curl'},{eq:'body weight',n:'decline sit-up'},{eq:'body weight',n:'chin-up'},
  {eq:'body weight',n:'hanging leg raise'},{eq:'body weight',n:'incline push-up'},{eq:'dumbbell'},
  {eq:'leverage machine',n:'my press'},{eq:'body weight',n:'hang',kit:[' Sandbag ']}]) exs.push(extra)
for (const e of exs) {
  const ex={id:e.id??'import',name:e.n??'',equipment:e.eq,machineKind:e.mk,needs:e.nd??[],kit:e.kit??[]}
  const kits=[[],['dumbbell'],['dumbbell','bench'],['pull-up bar'],['leverage machine'],eq.ALL_EQUIPMENT]
  const masks=kits.flatMap(equipment=>[[],['leg-press'],['leg-press','smith']].map(machines=>({equipment,machines,
    yes:eq.eqAvailable(equipment,e,machines)})))
  cases.push({op:'exercise',ex,needs:eq.accessoriesOf(e),masks})
}
for (const equipment of [[],['dumbbell'],['dumbbell','bench'],['roller'],['dumbbell','roller','bench','adjustable bench']]) {
  for (const version of [null,0,1,2,3,4]) {
    const p={id:'g',name:'Gym',equipment,kit:['Sandbag'],machines:['leg-press'],...(version==null?{}:{accV:version})}
    const probes=['0025','0047','0289','0314','0662','0585','2267','3381'].map(id=>EXIDX[id])
    for (const bench of ['adjustable','flat','none']) for(const enabled of [false,true]) for(const none of [false,true]) {
      const s={equipFilterOn:enabled,equipProfiles:[p],activeEquipId:'g',bench,dumbbells:{none:{on:none}}}
      cases.push({op:'profile',p,bench,enabled,none,active:eq.activeProfile(s),displayed:eq.benchKindOf(s),migrated:eq.profileEquipment(p),
        checklist:eq.withBench(equipment,bench),inList:eq.benchIn(equipment),usable:probes.map(e=>eq.exAvailable(s,e))})
    }
  }
}
// The upstream no-refinement and adjustable-bench tests exercise every historical movement.
const machineKit = ['leverage machine','sled machine','smith machine','assisted','dumbbell','bench','pull-up bar']
const coverage = [[], ['dumbbell'], ['leverage machine'], machineKit, eq.ALL_EQUIPMENT]
for (const e of EXDB) {
  const ex = {id:e.id, name:e.n, equipment:e.eq, machineKind:e.mk, needs:e.nd ?? [], kit:e.kit ?? []}
  cases.push({op:'historical', ex, needs:eq.accessoriesOf(e), usable:coverage.map(kit => eq.eqAvailable(kit,e,[]))})
}
golden('equipment',cases)
