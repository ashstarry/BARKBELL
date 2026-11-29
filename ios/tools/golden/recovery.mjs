// SPDX-License-Identifier: AGPL-3.0-only
// openGym recovery.js, recovery.test.js and recovery.cardio-rpe.test.js, e4a68a94.
import * as recovery from '../../../reference/openGym-ref/frontend/src/lib/recovery.js'
import { collect, writeCases } from './cardio-fixtures.mjs'
const {cases, trace} = await collect('recovery', recovery, {files:['recovery','recovery.cardio-rpe']})
for (const w of [0, 60, 120]) for (const r of [0, 1, 12, 13]) for (const unit of ['kg', 'lb']) trace('estimateSetRir', {w, r}, 110, unit)
writeCases('recovery', cases)
