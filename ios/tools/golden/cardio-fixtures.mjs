// SPDX-License-Identifier: AGPL-3.0-only
// Fixture writer for openGym cardio and recovery modules at e4a68a94.
import { readFileSync, writeFileSync } from 'node:fs'
import assert from 'node:assert/strict'

export function writeCases(module, cases) {
  const url = new URL('../../Packages/OpenGymCore/Tests/OpenGymCoreTests/Golden/' + module + '.json', import.meta.url)
  writeFileSync(url, JSON.stringify(cases) + '\n')
  console.log(module, cases.length)
}

// Reuse the inputs of the pinned tests, including their chained mutations. Capture each call
// to the real exported function before the next upstream assertion or mutation can change it.
const lib = new URL('../../../reference/openGym-ref/frontend/src/lib/', import.meta.url)
export const fixedNow = Date.UTC(2026, 10, 25, 18)
process.env.TZ = 'America/Los_Angeles'
Date.now = () => fixedNow
function matches(actual, partial) {
  if (partial && typeof partial === 'object') {
    for (const [key, value] of Object.entries(partial)) matches(actual[key], value)
  } else assert.deepEqual(actual, partial)
}
function expect(actual) {
  return {
    toBe: expected => assert.equal(actual, expected), toEqual: expected => assert.deepEqual(actual, expected),
    toBeNull: () => assert.equal(actual, null), toBeUndefined: () => assert.equal(actual, undefined),
    toBeGreaterThan: n => assert.ok(actual > n), toBeGreaterThanOrEqual: n => assert.ok(actual >= n),
    toBeLessThan: n => assert.ok(actual < n), toBeLessThanOrEqual: n => assert.ok(actual <= n),
    toBeCloseTo: (n, digits = 2) => assert.ok(Math.abs(actual - n) <= 0.5 * 10 ** -digits),
    toHaveLength: n => assert.equal(actual.length, n), toMatchObject: partial => matches(actual, partial),
  }
}
const normalize = value => JSON.parse(JSON.stringify(value ?? null, (_, v) => {
  if (v instanceof Map) return Object.fromEntries(v)
  if (v instanceof Set) return [...v]
  if (v === Infinity) return 'Infinity'
  return v
}))
export async function collect(module, original, { files = [module], prepare, includeSuite, imports = {} } = {}) {
  const cases = []
  let testName = '', customs = []
  const keys = ['gym_forgotten_v1', 'gym_forgotten_state_v1', 'gym_reopen_v1', 'gym_reminder_v1']
  const snapshot = a => a?.getItem
    ? Object.fromEntries(keys.filter(k => a.getItem(k) !== null).map(k => [k, JSON.parse(a.getItem(k))]))
    : a
  const trace = (op, ...args) => {
    const before = normalize(args.map(snapshot))
    const input = prepare ? normalize(prepare(op, args)) : before
    const result = original[op](...args)
    const output = op === 'anchorsByWorkout' ? args[0].map(w => Object.fromEntries(result.get(w) ?? [])) : result
    const row = {test: testName, op, args: input, result: normalize(output)}
    if (customs.length) row.custom = normalize(customs)
    for (const [i, arg] of args.entries()) {
      if (typeof arg === 'function' || arg instanceof Map || typeof arg !== 'object') continue
      const after = normalize(snapshot(arg))
      if (JSON.stringify(after) !== JSON.stringify(before[i])) (row.changed ??= {})[i] = after
    }
    cases.push(row)
    return result
  }
  const target = Object.fromEntries(Object.entries(original).map(([k, v]) => [k, typeof v === 'function' ? (...args) => trace(k, ...args) : v]))
  for (const file of files) {
    const contents = readFileSync(new URL(file + '.test.js', lib), 'utf8')
    const scope = {
      describe: (name, fn) => { if (!includeSuite || includeSuite(name)) fn() },
      it: (name, fn) => { testName = name; fn() },
      expect,
    }
    const pattern = /^import\s*\{([^}]+)\}\s*from '([^']+)'[^\n]*/gm
    for (const [, names, path] of contents.matchAll(pattern)) {
      if (path === 'vitest') continue
      const deps = path === './' + module + '.js' ? target : (imports[path] ?? await import(new URL(path, lib)))
      for (const name of names.split(',').map(s => s.trim()).filter(Boolean)) {
        if (name === 'registerCustom') scope[name] = xs => { customs = xs; deps[name](xs) }
        else scope[name] = deps[name]
      }
    }
    Function(...Object.keys(scope), contents.replace(pattern, ''))(...Object.values(scope))
  }
  testName = 'additional boundary inputs'
  return {cases, trace}
}
