// SPDX-License-Identifier: AGPL-3.0-only
// openGym vitals.js and its own tests at e4a68a94.
import * as vitals from '../../../reference/openGym-ref/frontend/src/lib/vitals.js'
import { collect, writeCases } from './cardio-fixtures.mjs'
const {cases, trace} = await collect('vitals', vitals)
const t = Date.parse('2026-11-01T01:00:00-07:00')
for (const hours of [0, 1, 2, 13, 14, 15, 16, 24]) for (const a of [0, 1, 2, null]) trace('sleepByDay', [{s:t, e:t+hours*3600000, a}])
for (const v of [0, 2.9, 3, 25, 140, 141, 300, 301, 150000, 150001]) trace('mergeVitals', {}, {steps:[{d:'2026-11-01',n:v}],hrv:[{t,v}],rhr:[{t,v}]}, {today:'2026-11-01'})
writeCases('vitals', cases)
