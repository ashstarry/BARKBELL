// SPDX-License-Identifier: AGPL-3.0-only
// Test-only ESM hook for openGym e4a68a94. Capture calls at the module boundary,
// including calls made by the upstream session builders in integration tests.
let instrumented
export function initialize({ target }) { instrumented = target }

export async function resolve(specifier, context, next) {
  if (specifier === 'vitest') return { url: new URL('assertions.mjs', import.meta.url).href, shortCircuit: true }
  return next(specifier, context)
}

export async function load(url, context, next) {
  const result = await next(url, context)
  // Node has no Vite build-time environment. Match the upstream web defaults.
  if (url.endsWith('.js') && result.source?.toString().includes('import.meta.env')) {
    result.source = result.source.toString().replaceAll('import.meta.env', '({})')
  }
  if (!url.endsWith('/' + instrumented + '.js') && !(instrumented === 'progression' && url.endsWith('/progression-copy.js'))) return result
  let source = result.source.toString()
  const names = []
  source = source.replace(/^export (function\s+(\w+)|const\s+(\w+)\s*=\s*(?:\([^\n]*?\)|\w+)\s*=>)/gm, (_, decl, f, c) => {
    names.push(f || c)
    return decl
  })
  if (instrumented === 'progression') source = source.replace('export { defaultIncrement }', () => { names.push('defaultIncrement'); return '' })
  for (const name of names) {
    source += '\nconst capture_' + name + ' = (...args) => globalThis.recordGolden(' + JSON.stringify(name) + ', args, ' + name + '(...args));\nexport { capture_' + name + ' as ' + name + ' };\n'
  }
  return { ...result, source }
}
