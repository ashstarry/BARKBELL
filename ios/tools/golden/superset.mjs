// SPDX-License-Identifier: AGPL-3.0-only
// Source: openGym frontend/src/lib/supersetFlow.js, superset-meta.js, history.js (supersetUnits, pairAdjacent,
// unpairSuperset, cleanupSg, applyIntensifierPlan's drop-set branch) and backoff.js at e4a68a94.
// b34 (docs/02 §5.57): the oracle for OpenGymCore `SupersetFlow`, `SupersetGroups`, `DropPlan` and `Backoff`.
// The upstream suites (supersetFlow.test.js, superset-meta.test.js) are replayed first and must pass under Node;
// the golden records are deterministic grids over the inputs the Swift API can express (well-formed arrays).
import * as flow from '../../../reference/openGym-ref/frontend/src/lib/supersetFlow.js'
import * as meta from '../../../reference/openGym-ref/frontend/src/lib/superset-meta.js'
import * as history from '../../../reference/openGym-ref/frontend/src/lib/history.js'
import * as backoff from '../../../reference/openGym-ref/frontend/src/lib/backoff.js'
import { readFileSync } from 'node:fs'
import vm from 'node:vm'
import assert from 'node:assert/strict'
import { root, golden } from './planner-support.mjs'

// ---- replay the upstream suites (vitest's describe/it/expect, enough of it)
const eq = (a, b) => assert.deepEqual(JSON.parse(JSON.stringify(a ?? null)), JSON.parse(JSON.stringify(b ?? null)))
const expect = (v) => ({
  toBe: w => assert.equal(v, w), toEqual: w => eq(v, w), toBeUndefined: () => assert.equal(v, undefined),
  toBeNull: () => assert.equal(v, null), toMatchObject: w => { for (const k of Object.keys(w)) eq(v[k], w[k]) },
  toHaveLength: n => assert.equal(v.length, n), not: { toBe: w => assert.notEqual(v, w) },
})
let upstream = 0
const pending = []
for (const file of ['supersetFlow.test.js', 'superset-meta.test.js']) {
  const text = readFileSync(new URL('reference/openGym-ref/frontend/src/lib/' + file, root), 'utf8')
    .replace(/^import [\s\S]*? from '[^']+'\s*/gm, '')
    // One upstream case imports the module again dynamically; the vm context already holds its exports.
    .replace(/await import\('\.\/supersetFlow\.js'\)/g, '({ ...globalThis })')
  vm.runInNewContext(text, { ...flow, ...meta, describe: (_, fn) => fn(), it: (_, fn) => { const r = fn(); if (r?.then) pending.push(r); upstream++ },
    expect: (v) => expect(v) })
}

await Promise.all(pending)

// ---- deterministic grids
const cases = []
const put = (name, args, expected) => cases.push(structuredClone({ name, args, expected: expected ?? null }))
let seed = 7
const rand = n => { seed = (seed * 1103515245 + 12345) % 2147483648; return seed % n }
const entry = done => ({ sets: done.map(d => ({ done: d })) })
const patterns = [[], [false], [true], [true, false], [true, true], [false, false], [true, false, false],
  [true, true, false], [true, true, true], [false, false, false, false], [true, true, false, false], [true, false, true]]

// supersetFlowStep: pairs and triples, every member done pattern, every member logged from
for (const size of [2, 3]) {
  for (let i = 0; i < 160; i++) {
    const entries = [entry(patterns[rand(patterns.length)])]
    for (let k = 0; k < size; k++) entries.push(entry(patterns[rand(patterns.length)]))
    entries.push(entry(patterns[rand(patterns.length)]))
    const unit = Array.from({ length: size }, (_, k) => k + 1)
    for (const from of [...unit, 0]) {
      const args = [entries.map(e => e.sets.map(s => s.done)), unit, from]
      put('supersetFlowStep', args, flow.supersetFlowStep(entries, unit, from))
    }
  }
}
put('supersetFlowStep', [[[true], [false]], [0], 0], flow.supersetFlowStep([entry([true]), entry([false])], [0], 0))

// units over 5 entries
const unitSets = [[[0], [1], [2], [3], [4]], [[0, 1], [2], [3, 4]], [[0], [1, 2, 3], [4]], [[0, 1, 2, 3, 4]], [[0], [1, 2], [3], [4]]]
for (let i = 0; i < 120; i++) {
  const entries = Array.from({ length: 5 }, () => entry(patterns[rand(patterns.length)]))
  const units = unitSets[rand(unitSets.length)]
  const done = entries.map(e => e.sets.map(s => s.done))
  for (let from = 0; from < 5; from++) put('nextUnfinishedUnit', [done, units, from], flow.nextUnfinishedUnit(entries, units, from))
  for (let from = 0; from < units.length; from++) for (const dir of [-1, 1]) for (const skip of [false, true]) {
    put('stepUnitIndex', [done, units, from, dir, skip], flow.stepUnitIndex(entries, units, from, dir, skip))
  }
  for (let cur = 0; cur < 6; cur++) put('insertionIndexAfterCurrentUnit', [units, cur, 5], flow.insertionIndexAfterCurrentUnit(units, cur, 5))
}
for (const unitDone of [false, true]) for (const lastUnit of [false, true]) {
  put('restAfterSet', [unitDone, lastUnit], flow.restAfterSet({ unitDone, lastUnit }))
}

// restSecFor: targets with an own rest, "no timer", a superset rest
const targets = [{}, { restSec: 180 }, { restSec: 45 }, { restOff: true }, { sgRest: 120 }, { restSec: 60, sgRest: 75 },
  { restSec: 0 }, { restSec: 90.4 }]
for (let i = 0; i < 200; i++) {
  const entries = Array.from({ length: 4 }, () => ({ target: targets[rand(targets.length)] }))
  const units = [[0], [1], [0, 1], [1, 2, 3], [2, 3], []]
  const unit = units[rand(units.length)]
  for (const def of [0, 90, 120]) put('restSecFor', [entries.map(e => e.target), unit, def], flow.restSecFor(entries, unit, def))
}

// superset groups over a list of moves: units, pairing, unpairing, cleanup, meta
const sgs = [null, 'a', 'b', 'sg-0-1']
for (let i = 0; i < 160; i++) {
  const n = 2 + rand(4)
  const items = Array.from({ length: n }, (_, k) => {
    const o = { id: 'e' + k }
    const g = sgs[rand(sgs.length)]
    if (g) o.sg = g
    if (g && rand(3) === 0) o.sgName = 'Pair ' + g
    if (g && rand(3) === 0) o.sgRest = [60, 90, 120][rand(3)]
    return o
  })
  put('supersetUnits', [items], history.supersetUnits(items))
  const first = rand(n - 1)
  const gid = rand(4) === 0 ? 'given' : null
  put('pairAdjacent', [items, first, first + 1, gid], history.pairAdjacent(items, first, first + 1, gid || undefined))
  put('pairAdjacent', [items, first + 1, first, null], history.pairAdjacent(items, first + 1, first))
  const idx = rand(n)
  put('unpairSuperset', [items, idx], history.unpairSuperset(items, idx))
  const copy = structuredClone(items)
  history.cleanupSg(copy)
  put('cleanupSg', [items], copy)
  for (const unit of history.supersetUnits(items)) put('supersetMeta', [items, unit], meta.supersetMeta(items, unit))
  const set = structuredClone(items)
  const name = rand(2) ? '  Arms finisher ' : '', rest = [0, 75, 90.6][rand(3)]
  meta.setSupersetMeta(set, 'a', { name, rest })
  put('setSupersetMeta', [items, 'a', name, rest], set)
}

// the planned drop chain on the last work row (`intensifier: { type: 'dropset', on: 'last', count, pct }`)
for (const w of [0, 20, 45, 60, 100, 102.5, 135]) for (const count of [1, 2, 3]) for (const pct of [10, 20, 25, undefined])
  for (const grid of [undefined, 2.5, 5]) for (const on of ['last', undefined]) {
    const rows = [{ w: Math.round(w * 0.5), r: 10, done: false, phase: 'warmup' }, { w, r: 8, done: false }, { w, r: 8, done: false }]
    const cfg = { intensifier: { type: 'dropset', count, ...(pct ? { pct } : {}), ...(on ? { on } : {}) } }
    put('applyIntensifierPlan', [rows, { count, pct: pct ?? null, last: on === 'last' }, grid ?? null], history.applyIntensifierPlan(rows, cfg, grid))
  }

// back-off sets
for (const top of [0, 22.5, 26, 60, 80, 81, 100]) for (const step of [0, 2, 2.5, 5]) {
  for (let k = 0; k < 5; k++) put('backoffAt', [top, k, step], backoff.backoffAt(top, k, step))
  put('backoffWeights', [top, 4, step], backoff.backoffWeights(top, 4, step))
}
for (const cfg of [null, {}, { backoff: true }, { backoff: true, mode: 'time' }, { backoff: true, pyramid: [1] },
  { backoff: true, intensifier: { type: 'restpause' } }, { backoff: 'yes' }]) put('isBackoff', [cfg], backoff.isBackoff(cfg))

console.log('upstream superset scenarios replayed:', upstream)
golden('superset', cases)
