#!/bin/bash
# Build the full app for the iOS simulator.
# Usage: Scripts/build-app.sh [derived-data-suffix]
# Agents MUST pass a unique suffix (e.g. their wave/task name) so parallel
# builds never share DerivedData.
set -euo pipefail
cd "$(dirname "$0")/.."
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
SUFFIX="${1:-main}"
xcodebuild \
  -project IdeaSpace.xcodeproj \
  -scheme IdeaSpace \
  -configuration Debug \
  -destination 'generic/platform=iOS Simulator' \
  -derivedDataPath ".build/dd-${SUFFIX}" \
  build
