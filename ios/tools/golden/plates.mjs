// SPDX-License-Identifier: AGPL-3.0-only
// openGym frontend/src/lib/plates.js @ e4a68a94
import * as plate from '../../../reference/openGym-ref/frontend/src/lib/plates.js'
import { fixture, movement, idOf } from './loading-fixtures.mjs'
const { record, write } = fixture('plates')
const racks = [null, {_ts:9}, {45:0}, {35:1,25:2}, {10:1,5:1}, {20:1,10:1},
  {45:1,35:1,25:1,15:1,10:1,5:1,2.5:1}, {20:2,10:0,5:'x',2.5:1.9},
  {20:4,15:2,10:2,5:2,4:1,3:1,2:1,1:1}, {3:2}, {2.5:3}, {20:2,10:1,5:1,2.5:1,2:1,1.5:1,1:1}]
for (const unit of ['kg','lb']) for (const rack of racks) {
  const plates = {[unit === 'kg' ? 'lb' : 'kg']:{20:4,_ts:3}}
  if (rack) plates[unit] = rack
  const S = {unit, plates}, inv = plate.inventoryFor(S)
  for (const w of [-1,0,0.25,0.3,1,1.25,3,4,20,45,99.75,100,150]) {
    record('editor',{S,w}, {inventory:inv,owns:plate.ownsPlates(S),sizes:plate.plateSizesFor(S),
      valid:plate.isPlateSize(w),pairs:plate.pairsOf(S,w),standard:plate.isStandardPlate(S,w),
      changed:plate.withPlatePairs(S,w,2.6,10),removed:plate.withoutPlateSize(S,w,11),reset:plate.withStandardPlates(S,12)})
  }
  for (const w of [-2,0,0.1,1,1.5,2.4,2.6,3,4.5,7.4,8.1,12.5,21.25,22.5,26,27.5,30,34,37.5,40,45,50,60,70,80,90,100,115,120,137.5,140,145,150,190,200,325,330,999999.75]) {
    record('stack',{S,w},plate.plateStack(w,inv))
    for (const [kind,base] of [['pairs',0],['pairs',20],['pairs',45],['single',0],['single',100],['none',20]]) {
      const row = plate.rowLoad(kind,w,base,inv)
      const next = plate.rowLoad(kind,w+5,base,inv)
      record('row',{S,w,kind,base},{row,same:plate.sameLoad(row,next),delta:plate.plateDelta(row?.plates,next?.plates)})
    }
  }
}
for (const eq of ['barbell','smith machine','dumbbell','body weight','weighted','sled machine','band','resistance band','unknown']) {
  const id = idOf(eq) ?? 'absent', ex = movement(id)
  for (const flag of [undefined,true,false]) for (const override of [null,'pairs','single','none','weird',{kind:'single',_ts:2},{kind:null,_ts:3}]) {
    const S = {unit:'lb',loadKind:{[id]:override}}, cfg = {id,bodyweight:flag}
    record('kind',{ex,cfg,override}, {kind:plate.loadKindFor(S,cfg), choice:plate.loadKindOf(override),
      updated:plate.withLoadKind({},id,override,25)[id]})
  }
}
for (const unit of ['kg','lb']) for (const [eq, rack, base, inc] of [
  ['barbell',{10:2,5:1},20,1.25],['barbell',{5:3},0,1.25],['barbell',null,null,1.25],
  ['sled machine',{20:1,10:1},0,2.5],['dumbbell',null,null,2],['dumbbell',{10:2},null,2],
  ['olympic barbell',{20:2,10:2},15,1.25]]) {
  const id=idOf(eq), S={unit,plates:{[unit]:rack},barWeights:base==null?{}:{[id]:base}}, cfg={id,inc}
  const grid=plate.dropGrid(S,cfg)
  for(const w of [0,12,15,16.8,48,48.74,50,55,64,100,999999]) record('drop',{S,ex:movement(id),inc,w},
    typeof grid==='number'?{step:grid}:{load:grid(w)})
}
// Specific machines, combined dumbbells, pin-stack unit changes and a profile-wide increment.
const exercises = await import('../../../reference/openGym-ref/frontend/src/lib/exercises.js')
for(const id of ['0294','0336',idOf('leverage machine'),idOf('barbell'),'0017','none']) {
  for(const unit of ['kg','lb']) for(const slot of [{},{dbLoad:'total'},{side:true},{bodyweight:true},{inc:2},{assisted:true}]) {
    for(const useStack of [false,true]) {
      const S = {unit,dumbbells:{[unit]:{weights:[4,8,12,16,21,24]}},dbLoad:{[id]:{mode:'each'}},
        wstep:{kg:0.5,lb:1}, stackWeights:useStack?{[id]:{unit:'lb',weights:[0,5.5,10,10,55,10001]}}:{}}
      const cfg = {id,...slot}
      exercises.setProfileSteps(S.wstep)
      try {
        const drop=plate.dropGrid(S,cfg)
        for(const w of [0,3.9,15.6,21,42.8,99.99]) record('profileGrid',{S,ex:movement(id),cfg,w},
          typeof drop === 'function' ? {load:drop(w)} : {step:drop})
      } finally { exercises.setProfileSteps({}) }
    }
  }
}
write()
