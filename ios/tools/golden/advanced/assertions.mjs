// SPDX-License-Identifier: AGPL-3.0-only
// Node-only adapters for the Vitest assertions used by the openGym e4a68a94 suites.
import assert from 'node:assert/strict'
import { isDeepStrictEqual } from 'node:util'

export const cases = []
const suites = []
const cleanups = []
const registrations = []
export function describe(name, body) {
  suites.push(name)
  try {
    const result = body()
    if (result instanceof Promise) registrations.push(result)
  } finally { suites.pop() }
}
describe.each = rows => (name, body) => rows.forEach(row => describe(name.replace('%s', row), () => body(row)))
export const finishRegistration = () => Promise.all(registrations)
const containsItems = Symbol('arrayContaining')
expect.arrayContaining = items => ({ [containsItems]: items })
export function afterEach(body) { cleanups.push(body) }
export function it(name, body) {
  cases.push({ name: [...suites, name].join(' / '), run: async () => {
    try { await body() } finally { for (const cleanup of cleanups) cleanup() }
  } })
}
it.each = rows => (name, body) => rows.forEach(row => {
  const args = Array.isArray(row) ? row : [row]
  it(name.replace('%s', args[0]), () => body(...args))
})
export const test = it
function matches(actual, expected) {
  if (expected === null || typeof expected !== 'object') return Object.is(actual, expected)
  return !!actual && Object.keys(expected).every(k => matches(actual[k], expected[k]))
}
export function expect(actual, message, inverse = false) {
  const check = (condition, expected) => assert.equal(inverse ? !condition : condition, true, message || ('Actual ' + JSON.stringify(actual) + ', expectation ' + String(expected)))
  return {
    get not() { return expect(actual, message, !inverse) },
    toBe: value => check(Object.is(actual, value), value),
    toEqual: value => {
      const subset = value?.[containsItems]
      const equal = subset ? Array.isArray(actual) && subset.every(v => actual.some(a => isDeepStrictEqual(a, v))) : isDeepStrictEqual(actual, value)
      check(equal, JSON.stringify(value))
    },
    toMatchObject: value => check(matches(actual, value), JSON.stringify(value)),
    toBeNull: () => check(actual === null, 'null'),
    toBeUndefined: () => check(actual === undefined, 'undefined'),
    toBeTruthy: () => check(!!actual, 'truthy'),
    toHaveLength: value => check(actual.length === value, value),
    toHaveProperty: key => check(Object.hasOwn(actual, key), key),
    toContain: value => check(actual.includes(value), value),
    toMatch: value => check(value.test(actual), value),
    toBeLessThan: value => check(actual < value, value),
    toBeGreaterThan: value => check(actual > value, value),
    toBeLessThanOrEqual: value => check(actual <= value, value),
    toBeGreaterThanOrEqual: value => check(actual >= value, value),
    toBeCloseTo: (value, digits = 2) => check(Math.abs(actual - value) < 0.5 * 10 ** -digits, value),
  }
}
