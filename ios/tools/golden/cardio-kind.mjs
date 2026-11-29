// SPDX-License-Identifier: AGPL-3.0-only
// openGym cardio-kind.js and cardio-kind.test.js, e4a68a94.
import { kindOfName, cardioStartSpeed } from '../../../reference/openGym-ref/frontend/src/lib/cardio-kind.js'
import { EXDB } from '../../../reference/openGym-ref/frontend/src/lib/exercises-data.js'
import { writeCases } from './cardio-fixtures.mjs'

const custom = ['Spazieren gehen', 'Caminhada na passadeira', 'Wandern', 'Rennvelo', 'Schwimmen', 'Laufband', 'Burpees', 'Natation', 'high knee run', 'hiking', 'ski step', 'briskly walking', null]
const examples = EXDB.filter(e => e.bp === 'cardio').map(e => [e.n, e.eq])
for (const name of custom) for (const eq of [null, 'stationary bike', 'stepmill machine', 'upper body ergometer', 'skierg machine', 'elliptical machine']) examples.push([name, eq])
writeCases('cardio-kind', examples.map(([name, equipment]) => ({name, equipment, kind: kindOfName(name, equipment), kmh: cardioStartSpeed(name, equipment), mph: cardioStartSpeed(name, equipment, 'mph')})))
