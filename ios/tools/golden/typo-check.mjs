// SPDX-License-Identifier: AGPL-3.0-only
// openGym typo-check.js, e4a68a94.
import { capture } from './advanced/capture.mjs'
await capture('typo-check', api => {
  for (const unit of ['kg', 'lb']) for (const assisted of [true, false]) {
    for (const w of [0, 4, 9.99, 10, 10.01, 19.99, 20, 20.01, 40, 40.01, 60, 60.01]) {
      for (const r of [0, 3, 4, 9, 16, 17, 20]) api.oddValues({ w, r }, { w: 20, r: 8 }, { unit, assisted, last: { w: 30, r: 9 } })
    }
  }
})
