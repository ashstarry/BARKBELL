// SPDX-License-Identifier: AGPL-3.0-only
// openGym frontend/src/lib/warmup-ramp.js @ e4a68a94
import * as ramp from '../../../reference/openGym-ref/frontend/src/lib/warmup-ramp.js'
import { liveReramp,rerampWarmups,insertWarmupRow } from '../../../reference/openGym-ref/frontend/src/lib/history.js'
import {fixture,movement} from './loading-fixtures.mjs'
const {record,write}=fixture('warmup-ramp')
for(const unit of ['kg','lb']) for(const w of [-2,0,6,8,9.999,10,14,20,24,29.999,30,39.999,40,50,59.999,60,100,135,140,100000]) {
  for(const bar of [0,20,45]) for(const compound of [true,false]) for(const bw of [true,false]) for(const assisted of [true,false]) {
    record('rungs',{unit,w,bar,compound,bw,assisted},ramp.autoRungs({work:w,kg:unit==='kg'?w:w*0.45359237,bar,compound,bw,assisted}))
  }
}
const saved=[{wb:true,r:12},{wp:50,r:8},{wp:67,r:5}]
for(const id of ['0043','0025','0294','0334','0652','0841','0585','0017','0336','unknown']) {
  const ex=movement(id)
  record('compound',{ex},ramp.isCompoundEx(id))
  for(const warmupAuto of ['off','all','compounds','unknown']) for(const slot of [{},{warmup:'own',warmupRows:saved},{warmup:'own'},
    {warmup:'auto'},{warmup:'none'},{warmupSets:2},{mode:'time'},{mode:'distance'},{min:10},{intensifier:{type:'restpause'}},
    {side:true},{assisted:true},{bodyweight:true},{mode:'time',warmup:'own',warmupRows:saved}]) {
    const cfg={id,...slot}, S={warmupAuto}, rows=[{r:5,w:30,warmup:true},{r:5,w:100}]
    const opts={unit:'kg',grid:2.5,floor:ex.eq==='barbell'?20:0}
    const block=ramp.warmupBlock(S,cfg,rows,opts)
    record('session',{ex,S,cfg,rows,opts},{source:ramp.warmupSource(S,cfg),block,applied:ramp.withWarmupBlock(S,cfg,rows,opts)})
  }
}
for(const unit of ['kg','lb']) for(const w of [0,8,20,24,30,40,60,70,80,100,135]) for(const floor of [0,20,45]) for(const grid of [2.5,[4,8,12,16,20,24]]) {
  for(const rungs of [saved,[{wp:0,r:5},{wp:60,r:3}],[{wb:true,r:10},{wp:70,r:3}],[{wp:40,r:5},{wp:95,r:1},{wp:99,r:1}]]) {
    for(const perSide of [false,true]) {
      const rows=ramp.rungRows(rungs,{work:w,grid,floor,perSide}), session=[...rows,{w,r:5}]
      record('rows',{unit,w,grid,floor,rungs,perSide},{rows,saved:ramp.ownRowsFromSession(session,floor)})
    }
  }
}
for(const value of [null,{}, {wp:'x',r:3},{wb:true,r:99},{wp:140,r:3},{wp:-1,r:-2},{wp:'',r:5},{wp:0,r:0.5},{wp:4.5,r:'7.5'},{wp:null,r:null}]) {
  record('clean',{value},ramp.cleanOwnRow(value))
}
for(const mode of ['reps','time','cardio','distance']) for(const assisted of [false,true]) for(const side of [false,true]) {
  const cfg={assisted,side,reps:9,weight:30}, unit='kg'
  for(const step of [1,2.5,5,10,[5,10,15,20,25,30]]) for(const end of [0,30,50]) {
    let rows=[{w:end,r:9,min:10,speed:7,incline:4,level:3,sec:45,m:20}]
    for(let i=0;i<3;i++){
      const next=insertWarmupRow(rows,mode,cfg,step,0)
      record('insert',{mode,cfg,unit,step,rows},next)
      rows=next
    }
    rows[0]={...rows[0],done:true}
    rows[1]={...rows[1],edited:true}
    rows[rows.length-1]={...rows.at(-1),w:end/2}
    for(const live of [true,false]) {
      const next=(live?liveReramp:rerampWarmups)(rows,step,0,assisted)
      record('reramp',{unit,step,rows,assisted,live},next)
    }
  }
}
for(const rows of [[{wb:true,r:10},{wp:40,r:5},{wp:0,r:3}],[],[{wp:67,r:4}]]) {
  for(const label of ['Bar','Barra']) record('summary',{rows,label},ramp.ownRowsLine(rows,label))
}
for(const [a,b] of [[[],[]],[[{wp:100,r:99}],[{wp:95,r:30}]],[[{},{}],[{}]],[[{wb:true,r:10}],[{wp:0,r:10}]]]) {
  record('same',{a,b},ramp.sameOwnRows(a,b))
}
write()
