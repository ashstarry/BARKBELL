// SPDX-License-Identifier: AGPL-3.0-only
// Capture expected values directly from the original openGym e4a68a94 implementation.
import { register } from 'node:module'
import { readdir, writeFile } from 'node:fs/promises'
import { cases, finishRegistration } from './assertions.mjs'

const lib = new URL('../../../../reference/openGym-ref/frontend/src/lib/', import.meta.url)
const destination = new URL('../../../Packages/OpenGymCore/Tests/OpenGymCoreTests/Golden/', import.meta.url)
export const original = name => import(new URL(name + '.js', lib))
export async function capture(target, grid) {
  if (process.versions.node.split('.')[0] !== '21') throw new Error('Generate fixtures with Node 21')
  register('./loader.mjs', { parentURL: import.meta.url, data: { target } })
  process.env.TZ = 'UTC'
  const RealDate = Date
  globalThis.Date = class extends RealDate {
    constructor(...args) { super(...(args.length ? args : [Date.UTC(2026, 10, 25, 12)])) }
    static now() { return Date.UTC(2026, 10, 25, 12) }
  }
  let seed = 63
  Math.random = () => ((seed = (Math.imul(seed, 1664525) + 1013904223) >>> 0) / 2 ** 32)
  const rows = []
  let label
  let decimals = () => 1
  const nonFinite = Object.freeze({ $number: 'invalid' })
  const snapshot = (k, v) => {
    if (k === 'img' || k === 'gif') return undefined
    if (typeof v === 'number' && !Number.isFinite(v)) return nonFinite
    return v
  }
  globalThis.recordGolden = (fn, args, output) => {
    if (label) {
      const row = { label, fn, args, result: output ?? null }
      if (fn === 'fmtSpeed') row.decimals = decimals()
      // JSON omits optional object keys, just as the saved workout format does.
      // Retain undefined in positional arguments for functions with JS defaults.
      row.args = args.map(v => v === undefined ? { $undefined: true } : v)
      rows.push(JSON.stringify(row, snapshot))
    }
    return output
  }
  const api = await original(target)
  decimals = (await original('format')).weightDecimals
  const files = (await readdir(lib)).filter(f => f.endsWith('.test.js') && (f.startsWith(target + '.') || f === target + '-copy.test.js')).sort()
  if (target === 'progression') files.push(...[
    'assisted', 'backoff', 'dumbbell-inventory', 'gym-split', 'ladders',
    'machine-stack', 'pyramid', 'warmup-assisted',
  ].map(name => name + '.test.js'))
  for (const name of files) await import(new URL(name, lib))
  await finishRegistration()
  for (const test of cases) {
    label = test.name
    try { await test.run() } catch (error) { throw new Error(label, { cause: error }) }
  }
  label = 'Additional input grid'
  const addCase = (fn, args, expected) => globalThis.recordGolden(fn, args, expected)
  await grid(api, addCase)
  const unique = [...new Set(rows)]
  if (target === 'progression' || target === 'strength-level') {
    const { EXIDX } = await original('exercises')
    const seen = new Set()
    const collect = v => {
      if (typeof v === 'string' && /^\d+$/.test(v) && EXIDX[v]) seen.add(v)
      if (v && typeof v === 'object') Object.values(v).forEach(collect)
    }
    for (const row of unique) collect(JSON.parse(row).args)
    const records = [...seen].sort().map(id => {
      const { n, bp, eq } = EXIDX[id]
      return { id, n, bp, eq }
    })
    await writeFile(new URL(target + '-exercise-inputs.json', destination), JSON.stringify(records) + '\n')
  }
  await writeFile(new URL(target + '.json', destination), '[\n' + unique.join(',\n') + '\n]\n')
  console.log(target, cases.length, 'upstream tests verified;', unique.length, 'golden cases')
}
