#!/bin/bash
# Run IdeaSpaceCore unit tests on macOS (fast, no simulator needed).
#
# Two phases, two PROCESSES — this split is load-bearing: SPM merges every
# test target into one runner process, and the migration tests materialize
# the legacy SchemaV1 entities, which corrupts SwiftData's process-global
# entity registry for any suite running in parallel beside them ("Failed to
# cast model … to Idea", ~1 in 3 runs). Main suites run first without them;
# the migration suite then runs alone in a fresh process.
set -euo pipefail
cd "$(dirname "$0")/../IdeaSpaceKit"
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
swift test --skip SchemaMigrationTests "$@"
swift test --filter SchemaMigrationTests "$@"
