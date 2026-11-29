// SPDX-License-Identifier: AGPL-3.0-only
// openGym incline.js, e4a68a94.
import { capture } from './advanced/capture.mjs'
await capture('incline', api => {
  for (const value of [-0.5, 0.2499, 0.24999999999999997, 0.49999999999999994, 0.25, 0.499, 0.5, 1, 29.75, 30, 39.74, 39.75, 40.5, ' ', 'bad']) {
    api.clampIncline(value)
    api.clampLevel(value)
  }
  for (const n of ['Run on treadmill', 'stationary bike run', 'aqua cycling', 'hiking', 'walking row', 'Trail trot', 'Escalera', 'cross trainer', 'skierg', 'outdoor walk', 'erg']) {
    for (const eq of ['', 'elliptical machine', 'stationary bike']) {
      for (const custom of [true, false]) {
        const ex = { n, eq, custom }
        api.inclineFits(ex); api.levelFits(ex); api.cardioCol(ex, [])
      }
    }
  }
})
