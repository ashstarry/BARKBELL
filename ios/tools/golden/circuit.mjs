// SPDX-License-Identifier: AGPL-3.0-only
// openGym circuit.js and circuit.test.js, e4a68a94.
import * as circuit from '../../../reference/openGym-ref/frontend/src/lib/circuit.js'
import { collect, writeCases } from './cardio-fixtures.mjs'
const { cases, trace } = await collect('circuit', circuit, {prepare(op, a) {
  if (op === 'stationsOf') return a.slice(0,2) // fixture callback returns the explicit station mode
  if (op === 'lockCues') return [a[0], Object.fromEntries(a[0].stations.map(s => [s.id, a[2](s.id)]))]
  return a
}})
for (const mode of ['intervals','runwalk','tabata','circuit','emom','amrap']) {
  const cfg = trace('defaultCircuit',mode)
  const station = {idx:0,id:'s',mode:'time',sec:15,reps:0,w:0}
  const run = trace('startRun',{wid:'w',sg:'g',unit:[0],cfg,stations:[station]},100000)
  for (const now of [99999,100000,109999,110000,110001,120000,300000,9999999]) {
    const {run:r} = trace('tickRun',run,now)
    trace('circuitClock',r,now)
    trace('elapsedOf',r,now)
    trace('leftOf',r,now)
    trace('stepEndsAt',r)
    trace('stationNow',r,0)
    trace('finishedAsPlanned',trace('runResult',r))
  }
}
writeCases('circuit',cases)
