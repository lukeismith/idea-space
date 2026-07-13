#!/bin/bash
# Run IdeaSpaceCore unit tests on macOS (fast, no simulator needed).
set -euo pipefail
cd "$(dirname "$0")/../IdeaSpaceKit"
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
swift test "$@"
