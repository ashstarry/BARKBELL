// SPDX-License-Identifier: AGPL-3.0-only
// Upstream openGym e4a68a94: equipment, machine-kinds, exercise-substitutes, starter, starter-plans.
import { resource } from './planner-support.mjs'
import { ALL_EQUIPMENT } from '../../../reference/openGym-ref/frontend/src/lib/equipment.js'
import * as mk from '../../../reference/openGym-ref/frontend/src/lib/machine-kinds.js'
import { SUBSTITUTE_FAMILIES } from '../../../reference/openGym-ref/frontend/src/lib/exercise-substitutes.js'
import { STARTER_PLANS, AWAY_PLANS } from '../../../reference/openGym-ref/api/coach/core/starter-plans.js'
import { starterProgrammeOptions, buildStarterProgramme } from '../../../reference/openGym-ref/frontend/src/lib/starter.js'
import es from '../../../reference/openGym-ref/frontend/src/locales/es.js'

const label = x => ({ en: x, es: es[x] ?? x })
resource('PlannerTables', {
  equipment: ALL_EQUIPMENT, groups: mk.MACHINE_GROUPS.map(g => ({id:g.id, label:label(g.label())})),
  kinds: mk.MACHINE_KINDS.map(({id, group, icon, aliases, label: name}) => ({
    id, group, icon, aliases, label:label(name()), count:mk.KIND_COUNT[id],
    equipment:mk.machineFields([], [id]).equipment
  })),
  families: SUBSTITUTE_FAMILIES, awayPlans: AWAY_PLANS,
  templates: Object.entries(STARTER_PLANS).map(([id, {routines, schedule}]) => ({
    id, routines:routines.map(([key, name, emoji, list]) => ({
      key, name, emoji, entries:list.map(([id, sets, amount, mode]) => ({id, sets, amount, mode}))
    })), schedule:schedule.map(([day,key]) => ({day,key}))
  })),
  programmes: starterProgrammeOptions().map(({id,days}) => {
    const result = buildStarterProgramme(id, '', 0)
    const names = result.routines.map(r=>r.name)
    const template = Object.entries(STARTER_PLANS).find(([,plan]) => JSON.stringify(plan.routines.map(r=>r[1])) === JSON.stringify(names))
    if (!template) throw Error(id)
    return {id,days,plan:template[0],weeks:result.programme.weeks}
  })
})
