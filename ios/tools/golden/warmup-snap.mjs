// SPDX-License-Identifier: AGPL-3.0-only
// openGym frontend/src/lib/warmup-snap.js @ e4a68a94
import * as snap from '../../../reference/openGym-ref/frontend/src/lib/warmup-snap.js'
import {fixture} from './loading-fixtures.mjs'
const {record,write}=fixture('warmup-snap')
for(const unit of ['kg','lb']) for(const grid of [null,0,-5,0.1,1.25,2.5,10,[],[4,8,12,16,20],[10,20,30,40,50,60]]) {
  for(const x of [-2,0,0.00001,0.3,3.9999999,10,20,40,57,99.99999,100000]) {
    record('snap',{unit,x,grid},snap.snapDown(x,grid))
    for(const [rung,base] of [[{wb:true},20],[{wp:0},10],[{wp:40},20],[{wp:60},0],[{wp:99},-1],[{wp:120},0],[{},0]]) {
      record('rung',{unit,grid,x,rung,base},snap.rungWeight(rung,x,grid,base))
    }
  }
}
for(const row of [null,{}, {wb:true},{wb:false},{wp:null},{wp:'60'},{wp:0},{wp:25}]) record('marker',{row},snap.isRungRow(row))
write()
