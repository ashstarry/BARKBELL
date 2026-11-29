// SPDX-License-Identifier: AGPL-3.0-only
// openGym speed.js, e4a68a94.
import { capture, original } from './advanced/capture.mjs'
await capture('speed', async api => {
  const { setWeightDecimals } = await original('format')
  for (const unit of ['kmh', 'mph']) {
    for (const precision of [1, 2]) {
      setWeightDecimals(precision)
      for (const value of [null, 'bad', -5.55, -0.025, 0, 0.005, 0.05, 3.32, 9.64, 40.04, 10000.2]) api.fmtSpeed(value, unit)
    }
  }
})
