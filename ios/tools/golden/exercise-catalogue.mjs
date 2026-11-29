// SPDX-License-Identifier: AGPL-3.0-only
// Source: openGym catalogue/exercises and catalogue/i18n/es.json, exercises.js and locales/es.js at e4a68a94.
import { createHash } from 'node:crypto'
import { rosterIDs, read, resource, golden } from './planner-support.mjs'
import { EXIDX } from '../../../reference/openGym-ref/frontend/src/lib/exercises.js'
import esTerms from '../../../reference/openGym-ref/frontend/src/locales/es.js'
const es = read('reference/openGym-ref/catalogue/i18n/es.json')
const supplement = read('ios/tools/golden/roster-es-supplement.json')
// Deliberate deviation 4 (OPENGYM_PORT.md): a few reviewed text corrections, each pinned to the digest of the
// upstream text it replaces, so an upstream edit forces a fresh review instead of silently overriding it.
const corrections = read('ios/tools/golden/roster-text-corrections.json')
// 200 founder-approved moves plus the 15 common lifts added in TASK-015.
const ROSTER_SIZE = 215
if (new Set(rosterIDs).size !== ROSTER_SIZE || rosterIDs.length !== ROSTER_SIZE) throw Error('Invalid illustrated roster')
for (const id of Object.keys(corrections)) if (!rosterIDs.includes(id)) throw Error('Correction outside roster: ' + id)
const translated = term => {
  if (!esTerms[term]) throw Error('Missing Spanish label: ' + term)
  return esTerms[term]
}
const digest = steps => createHash('sha256').update(steps.join('\n')).digest('hex')
const corrected = (id, language, steps) => {
  const fix = corrections[id]?.[language]
  if (!fix) return steps
  if (fix.sourceSHA256 !== digest(steps) || fix.instructions.length !== steps.length)
    throw Error('Review ' + language + ' correction against updated source: ' + id)
  return fix.instructions
}
const spanishName = id => {
  const fix = corrections[id]?.spanishName
  if (!fix) return es[id].name
  if (fix.source !== es[id].name) throw Error('Review Spanish name correction against updated source: ' + id)
  return fix.name
}
const upstreamSpanishSteps = (id, e) => {
  const steps = es[id].instructions
  if (steps?.length) return steps
  const extra = supplement[id]
  if (extra?.englishSHA256 !== digest(e.instructions) || extra.instructions.length !== e.instructions.length)
    throw Error('Review Spanish steps against updated source: ' + id)
  return extra.instructions
}
const spanishSteps = (id, e) => corrected(id, 'spanish', upstreamSpanishSteps(id, e))
const entries = rosterIDs.map(id => {
  const e = read('reference/openGym-ref/catalogue/exercises/' + id + '.json')
  const { n, bp, eq, tg, mg, cat, sm, nd, mk } = EXIDX[id]
  const movement = { id, name:n, bodyPart:bp, equipment:eq, target:tg, mainMuscle:mg ?? '', category:cat,
    secondaryMuscles:sm ?? [], needs:nd ?? [], kit:[], machineKind:mk, custom:false }
  const english = { name:e.name, bodyPart:e.bodyPart, equipment:e.equipment, target:e.target,
    secondaryMuscles:e.secondaryMuscles, instructions:corrected(id, 'english', e.instructions) }
  return {movement, textSource:e.textSource, english, spanish:{name:spanishName(id), bodyPart:translated(e.bodyPart), equipment:translated(e.equipment),
    target:translated(e.target), secondaryMuscles:e.secondaryMuscles.map(translated), instructions:spanishSteps(id, e)}}
})
resource('ExerciseCatalogue', entries)
// Golden retains text fields from the raw source, independently of the Swift resource schema. A corrected record
// also keeps the upstream text it replaces (upstream*), so the deviation stays visible in the comparison data.
golden('exercise-catalogue', rosterIDs.map(id => {
  const e = read('reference/openGym-ref/catalogue/exercises/' + id + '.json')
  const record = { id, name:e.name, bodyPart:e.bodyPart, equipment:e.equipment, target:e.target, secondary:e.secondaryMuscles,
    steps:corrected(id, 'english', e.instructions), esName:spanishName(id), esSteps:spanishSteps(id, e),
    esBody:translated(e.bodyPart), esEquipment:translated(e.equipment), esTarget:translated(e.target),
    esSecondary:e.secondaryMuscles.map(translated) }
  if (corrections[id]) Object.assign(record, { upstreamSteps:e.instructions, upstreamEsName:es[id].name,
    upstreamEsSteps:upstreamSpanishSteps(id, e) })
  return record
}))
