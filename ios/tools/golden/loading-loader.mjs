// SPDX-License-Identifier: AGPL-3.0-only
// Node-only tracing for the openGym e4a68a94 loading suites.
import * as trace from './advanced/loader.mjs'
export const initialize = trace.initialize
export const resolve = trace.resolve
export async function load(url, context, next) {
  const result = await trace.load(url, context, next)
  if (!url.endsWith('/plates.js')) return result
  // Keep the actual closure and its behavior. The recipe reconstructs the same grid
  // in Swift when a session-start integration test passes it to warmupBlock.
  const source = result.source.toString()
  if (!source.includes('export function dropGrid(')) return result
  return {...result,source:source.replace('export function dropGrid(', 'function originalGrid(') + `
export function dropGrid(S,cfg) {
  const grid=originalGrid(S,cfg)
  if(typeof grid==='function') globalThis.loadingGrids.set(grid,{S,cfg})
  return grid
}
`}
}
