// SPDX-License-Identifier: AGPL-3.0-only
// openGym activities.js and activities.test.js, e4a68a94.
import * as activities from '../../../reference/openGym-ref/frontend/src/lib/activities.js'
import { collect, writeCases, fixedNow } from './cardio-fixtures.mjs'
const {cases, trace} = await collect('activities', activities, {
  prepare(op, args) {
    if (op === 'splitSportWorkouts') return [args[0], Object.fromEntries(args[0].flatMap(w => w.entries.map(e => [e.id, args[1](e)])))]
    if (op === 'mergeImportedActivities' && args.length < 3) return [...args, fixedNow]
    return args
  },
})
const day = '2026-11-21', start = Date.parse(day + 'T09:00:00')
for (const sport of activities.SPORTS) {
  const row = {d:day, sport, min:42.5, at:start, src:'ah', km:1.234}
  const state = {activities:{a:row}}
  trace('activityStimuli',state,fixedNow)
  trace('activitiesOn',state,day)
  trace('activityDays',state)
  trace('activityName',row)
  trace('activityCountsStreak',{activityStreak:true})
  trace('healthActivityId',{sport,start},'ah')
}
for (const min of [0.49,0.5,1440,1441]) for (const km of [0,999.999,1000]) trace('readActivity',{d:day,sport:'swim',min,km})
for (const km of [0, 0.123456789, 8.1]) trace('activityLine', {sport:'run', min:42, km})
for (const min of [0,1,42.5]) trace('activityLine', {sport:'swim', title:'Pool', min})
// Generate the approved default via upstream's existing translation hook.
for (const item of cases) {
  if (item.op === 'activityLine') {
    item.upstream = item.result
    item.result = activities.activityLine(item.args[0], (key, value) =>
      key === '{0} min' ? (value == null ? '' : value + ' min') : key)
  }
}
writeCases('activities',cases)
