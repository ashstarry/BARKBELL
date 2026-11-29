# Regenerating OpenGymCore

From the BARKBELL repository root, with the checked-out openGym revision `e4a68a94` and Node v21.6.0 on PATH, run

```sh
node ios/tools/golden/generate.mjs
```

The command runs every generator in a separate Node process, writes the package resources and all test snapshots, reports the count in each module, and exits on the first failure. The local checkout supplies the JavaScript, test inputs, starter templates, rules and exercise text. The build uses Node's bundled parser for the progression/strength resource. There are no npm or Swift package dependencies.

The tests load the JSON as SwiftPM test resources. For recorded workout fields, absent keys and JSON null have distinct meanings. Snapshots retain string exercise IDs, the order of rows and duplicate plate denominations. The starter generator also records the unrestricted answer so a changed prescription can be traced to the roster filter. The Spanish supplement has one source digest per exercise to flag edits to the original steps.

From `ios/Packages/OpenGymCore` verify with

```sh
swift build --disable-sandbox
swift test --disable-sandbox
```

In the managed workspace, export writable compiler cache paths in the package directory first.

```sh
export CLANG_MODULE_CACHE_PATH="$PWD/.build/clang-cache"
export SWIFTPM_MODULECACHE_OVERRIDE="$CLANG_MODULE_CACHE_PATH"
```

Module case counts count whole input/output records. Many records compare several fields, rows or equipment combinations. XCTest counts and Node upstream-suite counts are reported separately in the package STATUS.md.
