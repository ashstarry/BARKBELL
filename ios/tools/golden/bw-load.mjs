// SPDX-License-Identifier: AGPL-3.0-only
// openGym frontend/src/lib/bw-load.js and history.js @ e4a68a94
import * as bw from '../../../reference/openGym-ref/frontend/src/lib/bw-load.js'
import { sessionVolume } from '../../../reference/openGym-ref/frontend/src/lib/history.js'
import { fixture,movement } from './loading-fixtures.mjs'
process.env.TZ='America/Los_Angeles'
const {record,write}=fixture('bw-load')
for (const flag of [null,false,true,1,'true']) record('enabled',{flag},bw.countsBodyweight({volumeBodyweight:flag}))
for (const id of ['0652','0251','0662','1182','0493','0279','0017','0841','0129','0970','0025','nope']) {
  record('exercise',{ex:movement(id)},bw.bodyLoadOf(id))
  for (const on of [false,true]) for (const weight of [0,80]) for (const volumeWarmups of [false,true]) {
    const sets=[{w:0,r:8,done:true},{w:10,r:5,done:true},{w:0,r:8,done:false},{w:0,r:5,done:true,warmup:true},
      {w:20,r:5,done:true,type:'dropset',drops:[{w:0,r:4}]},{w:100,r:5,done:true},{w:0,r:0,sec:30,done:true,mode:'time'}]
    const S={unit:'kg',volumeBodyweight:on,volumeWarmups}, session={bw:weight,entries:[{id,target:{sets:2,reps:8},sets}]}
    record('volume',{ex:movement(id),S,session},sessionVolume(session,S))
  }
}
for (const n of ['dip','reverse dip','floor dip','ring dip','bench dip','chin-up hold','scapular pull-up','muscle up',
 'pushup on knees','knee push-ups','incline push-up','decline push-up','wall push up','pike push-up','Assisted Chin-up']) {
  for(const eq of ['body weight','weighted','suspension trainer','rope','leverage machine','dumbbell','band']) {
    for(const bp of ['back','cardio']) { const ex={n,eq,bp}; record('exercise',{ex},bw.bodyLoadOf(ex)) }
  }
}
for (const unit of ['kg','lb']) for (const records of [[],[{d:'2026-10-10',w:82},{d:'2026-10-01',w:80},{d:'2026-10-20',w:84}],
 [{d:'2026-03-08',w:80,ins:[{id:'a',w:80,at:'3:14'}]},{d:'2026-03-09',w:82,t:Date.parse('2026-03-09T16:00:00')},{w:99},{d:'2026-03-07',w:-3}],
 [{d:'2026-10-01',w:'150',ins:[]},{d:'2026-10-03',w:160,t:1}]]) {
  for(const day of ['2026-03-08','2026-03-09','2026-09-01','2026-10-02','2026-10-04','2026-10-07','2026-10-19','2026-12-01','bad']) {
    for(const start of [undefined,Date.parse(day+'T10:00:00')||0]) for(const own of [undefined,-1,0,79]) {
      const session={d:day,start,bw:own}; record('weighIn',{unit,records,session},bw.bodyweightFor(session,{bodyweight:records}))
    }
  }
}
write()
