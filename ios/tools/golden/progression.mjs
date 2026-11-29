// SPDX-License-Identifier: AGPL-3.0-only
// openGym progression.js and progression-copy.js, e4a68a94.
import { capture, original } from './advanced/capture.mjs'
await capture('progression', async (api, addCase) => {
  for (const mode of ['reps', 'time', 'cardio', 'distance']) {
    const rules = api.POLICIES_FOR[mode] || ['off']
    addCase('progressionOptions', [mode], rules.map(policy => ({
      policy, name: api.POLICY_NAME[policy], detail: api.POLICY_DESC[policy], misses: api.DELOAD_AFTER[policy] || null,
    })))
  }
  const { buildPlannedEntry } = await original('session-start')
  for (const dbLoad of ['each', 'total']) for (const logged of ['as', 'each', 'total']) for (const unit of ['kg', 'lb']) {
    const id = '0289'
    const slot = { id, sets: 2, reps: 8, weight: 0, dbLoad }
    const row = { w: 40, r: 8, done: true }
    const entry = { id, target: { ...slot, dbLoad: logged }, sets: [row, row] }
    const profile = { unit: 'kg', exUnit: { [id]: { unit } }, exWeights: {}, workouts: [{ entries: [entry] }] }
    const plan = buildPlannedEntry(profile, slot, {}, {}).plan
    addCase('recordedPrescription', [profile, slot, {}], { unit, plan })
  }
  for (const factor of [0.49, 0.5, 0.9, 0.95, 0.96, null]) {
    api.isValidDeloadFactor(factor)
    for (const weight of [1, 5, 17.5, 42.5, 185]) for (const perSide of [true, false]) {
      for (const owned of [null, [2, 5, 7, 13, 18, 19]]) {
        api.selectDeloadCandidate({ currentWeight: weight, targetWeight: weight, targetReps: 8,
          reps: 8, repsMin: 5, step: 2.5, perSide, owned, factor })
      }
    }
  }
  for (const cfg of [{ id: '0659' }, { id: 'test-rung' }]) {
    const slot = { ...cfg, sets: 1, reps: 8, prog: 'ladder' }
    const workouts = [{ entries: [{ id: cfg.id, target: slot, sets: [{ w: 0, r: 8, done: true }] }] }]
    api.nextPrescription({ workouts, ladders: [{ id: 'custom', steps: ['test-rung', 'next-rung'] }] }, slot, {})
  }
  for (const step of [0.001, 0.125, 0.25, 1.25, 2.5, 5]) {
    api.stepPlaces(step)
    for (const value of [0, 0.25, 1.12345, 65.625]) api.roundToStep(value, step)
  }
  for (const prog of api.POLICIES) for (const unit of ['kg', 'lb']) {
    for (const completed of [0, 7, 8, 12]) {
      const cfg = { id: '0025', sets: 2, reps: 8, weight: 42.5, prog }
      const entry = { id: cfg.id, target: cfg, sets: [1, 2].map(() => ({ w: 42.5, r: completed, done: completed > 0 })) }
      api.nextPrescription({ unit, workouts: [{ entries: [entry] }] }, cfg, {})
    }
  }
  for (const step of [0.125, 0.25, 1, 1.25, 2.5, 5, 10]) for (const w of [-1, 0, 1, 2.5, 4.625, 18, 20.5]) {
    api.snapWeight(w, step); api.addStep(w, step, step); api.stepWeight(w, step, -1); api.deloadTo(w, step)
  }
})
