// SPDX-License-Identifier: AGPL-3.0-only
// Replay the original assertions and capture each call through the module boundary.
// openGym frontend/src/lib bar, plates, bw-load, warmup-ramp, warmup-snap @ e4a68a94
import { register } from 'node:module'
import { cases, finishRegistration } from './advanced/assertions.mjs'
const target = process.argv[2]
const files = {
  plates:['plates.test','plates-custom.test'],
  bar:['bar.test','bar-defaults.test','bar-nobar.test'],
  'bw-load':['bw-load.test'],
  'warmup-ramp':['warmup-ramp.test'],
  'warmup-snap':['warmup-ramp.test']
}[target]
if (!files) throw Error('Missing suite for ' + target)
process.env.TZ='America/Los_Angeles'
Date.now=()=>1795608000000
let seed=271
Math.random=()=>((seed=(Math.imul(1664525,seed)+1013904223)>>>0)/2**32)
globalThis.loadingGrids=new WeakMap()
register('./loading-loader.mjs',{parentURL:import.meta.url,data:{target}})
const lib=new URL('../../../reference/openGym-ref/frontend/src/lib/',import.meta.url)
let label, exercise
const records=new Set()
const snapshot=(key,value)=>{
  if(key==='img'||key==='gif') return undefined
  if(typeof value==='function') {
    const recipe=globalThis.loadingGrids.get(value)
    if(recipe) return {profile:recipe.S,slot:recipe.cfg,ex:exercise(recipe.cfg?.id)}
    // The upstream snapDown unit test supplies this specific callback.
    if(String(value).replaceAll(' ','')==='x=>Math.floor(x/10)*10') return {floorToTen:true}
    throw Error('Unrecognized loading function in '+label)
  }
  return value
}
globalThis.recordGolden=(name,args,output)=>{
  if(!label) return output
  const state=args[0], cfg=args[1]
  let ex
  if(['usesBar','isCompoundEx','bodyLoadOf'].includes(name)) {
    const v=args[0]
    ex=exercise(v?.id ?? v)
    if(typeof v==='object' && v?.eq!=null) ex=exercise(v)
  }
  if(['barWeightFor','baseWeightFor','loadKindFor','dropGrid','warmupSource','warmupBlock','withWarmupBlock'].includes(name)) {
    ex=exercise(cfg?.eq ? cfg : cfg?.id ?? cfg)
  }
  const add=(expected,extra={})=>{
    records.add(JSON.stringify({operation:'upstream',input:{label,name,args,ex,...extra},expected:expected??null},snapshot))
  }
  if(typeof output==='function') {
    if(name!=='dropGrid') throw Error(name)
    return x=>{const y=output(x);add(y,{at:x});return y}
  }
  add(output)
  return output
}
const {exerciseOf}=await import(new URL('exercises.js',lib))
exercise=value=>{
  const {id,n,eq,bp,cat}=exerciseOf(value)??{}
  return {id,n,eq,bp,cat}
}
for(const file of files) await import(new URL(file+'.js',lib))
await finishRegistration()
for(const t of cases) {
  label=t.name
  try {await t.run()} catch(e){throw new Error(label,{cause:e})}
}
console.error(target+': '+cases.length+' upstream tests passed, '+records.size+' captured calls')
console.log('['+[...records].join(',')+']')
