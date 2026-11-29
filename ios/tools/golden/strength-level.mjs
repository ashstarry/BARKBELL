// SPDX-License-Identifier: AGPL-3.0-only
// openGym strength-level.js, e4a68a94.
import { capture } from './advanced/capture.mjs'
await capture('strength-level', (api, addCase) => {
  for (const rank of api.LEVELS) addCase('strengthRankName', [rank], api.LEVEL_NAME[rank])
  for (const sex of ['male', 'female', 'unknown', null]) api.sexOf({ sex })
  for (const birthYear of [1899.4, 1899.5, 1900, 1985.5, 2026, 2027, null]) api.ageOf({ birthYear }, 2026)
  api.thresholdsFor('unknown', {})
  for (const [lift, standard] of Object.entries(api.STANDARDS)) {
    for (const id of standard.ids) api.liftOf(id)
    for (const sex of [null, 'male', 'female']) for (const age of [null, 39, 40, 42.5, 50, 59.5, 60, 75, 80, 81]) {
      const thresholds = api.thresholdsFor(lift, { sex, age })
      for (const t of thresholds) for (const delta of [-1.01e-9, -1e-9, 0]) api.levelAt(t + delta, thresholds)
    }
    for (const formula of ['epley','brzycki','lombardi','oconner','mayhew','wathan','lander','weighted']) {
      for (const reps of [1, 6, 12, 13, 15, 16]) {
        const id = standard.ids[0]
        const target = { mode: 'reps', dbLoad: 'total' }
        const S = { bodyweight: [{ w: 71.5 }], oneRmFormula: formula, workouts: [{ entries: [{ id, target, sets: [{ w: 72.5, r: reps, done: true, rir: 1 }] }] }] }
        api.strengthLevel(S, id)
      }
    }
  }
})
