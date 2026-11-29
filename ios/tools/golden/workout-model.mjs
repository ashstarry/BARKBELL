// SPDX-License-Identifier: AGPL-3.0-only
// Source: openGym frontend/src/lib/workout-model.js and workout-model.test.js at e4a68a94.
import * as model from '../../../reference/openGym-ref/frontend/src/lib/workout-model.js'
import { readFileSync,writeFileSync } from 'node:fs'
import vm from 'node:vm'
import assert from 'node:assert/strict'
import { root,golden } from './planner-support.mjs'
const prefix = 'reference/openGym-ref/frontend/src/lib/workout-model'
const source = readFileSync(new URL(prefix+'.js', root),'utf8').replace(/^export /gm,'')
const names = Object.keys(model).filter(k=>typeof model[k]==='function')
writeFileSync(new URL('ios/Packages/OpenGymCore/Sources/OpenGymCore/Resources/WorkoutEdits.js',root),
  '// SPDX-License-Identifier: AGPL-3.0-only\n// Source: openGym frontend/src/lib/workout-model.js at e4a68a94.\n'+source+
  '\nObject.assign(globalThis, {' + names.join(', ') + '})\n')
const cases = []
const capture = (name,args,origin) => {
  // Upstream's snapping-function example uses downward ten-unit rounding. Keep its result as a typed grid callback case.
  const out = model[name](...args)
  const input = args.map(v => typeof v === 'function' ? {snapExample:String(v)} : v ?? null)
  cases.push(structuredClone({name,args:input,expected:out ?? null,origin}))
  return out
}
let origin = ''
const api = Object.fromEntries(names.map(k=>[k,(...args)=>capture(k,args,origin)]))
const eq = (a,b) => assert.deepEqual(JSON.parse(JSON.stringify(a)),JSON.parse(JSON.stringify(b)))
const expect = v => ({
  toBe:w=>assert.equal(v,w), toEqual:w=>eq(v,w), toBeUndefined:()=>assert.equal(v,undefined),
  toBeNull:()=>assert.equal(v,null),toHaveLength:n=>assert.equal(v.length,n),
  toMatchObject:w=>{ for (const k of Object.keys(w)) eq(v[k],w[k]) },
  not:{toBe:w=>assert.notEqual(v,w)}
})
const tests = readFileSync(new URL(prefix+'.test.js',root),'utf8').replace(/^import [\s\S]*? from '[^']+'\s*/gm,'')
vm.runInNewContext(tests,{...api,syncSides:api.syncSideAggregate,WEIGHT_ORIGIN_MANUAL:model.WEIGHT_ORIGIN_MANUAL,
  describe:(_,fn)=>fn(), it:(name,fn)=>{origin=name;fn()},expect})
for (const row of [null,{}, {phase:' WARM_UP '},{phase:'x',warmup:true},{warmup:true},{unit:'mins',speed:0},
  {mode:' AMRAP ',r:4},{m:3},{r:0,m:20},{failure:true},{done:1,w:'2.5',r:4},
  {type:'dropset',done:true,w:5,r:3,drops:[{w:3,r:4}]},
  {sides:{L:{done:true,w:3,r:4},R:{done:false,w:8,r:2}}}]) {
  for (const name of ['phaseForSet','isWarmupRow','setType','isDropSet','isRestPauseSet','isClusterSet','isFailureSet',
    'toggleFailure','dropsOf','clustersOf','extraVolumeOf','isSideSet','hasCompletedWork','completedVolumeOf','modeForEntry']) capture(name,[row],'grid')
  for (const target of [{},{mode:'distance'},{unit:'seconds'},{min:0}]) capture('modeForSet',[row,target],'grid')
}
for (const mode of [null,' Time ','seconds','bogus','distance']) for (const fallback of ['cardio','invalid']) capture('normalizeMode',[mode,fallback],'grid')
golden('workout-model',cases)
