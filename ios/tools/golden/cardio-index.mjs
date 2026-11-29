// SPDX-License-Identifier: AGPL-3.0-only
// Numeric-ID compatibility index derived from openGym cardio-kind.js and exercises.js, e4a68a94.
import { EXIDX } from '../../../reference/openGym-ref/frontend/src/lib/exercises.js'
import { kindOfName } from '../../../reference/openGym-ref/frontend/src/lib/cardio-kind.js'
import { writeFileSync } from 'node:fs'
const groups = {}
for (const id of Object.getOwnPropertyNames(EXIDX)) {
  const ex = EXIDX[id], kind = kindOfName(ex.n, ex.eq)
  if (kind || ex.bp === 'cardio') (groups[(ex.bp === 'cardio' ? 'cardio/' : 'other/') + (kind ?? '')] ??= []).push(id)
}
writeFileSync(new URL('../../Packages/OpenGymCore/Sources/OpenGymCore/Resources/CardioIndex.json',import.meta.url), JSON.stringify(groups) + '\n')
