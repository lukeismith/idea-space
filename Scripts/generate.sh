#!/bin/bash
# Regenerate IdeaSpace.xcodeproj from project.yml.
# ONLY the tech lead runs this (between waves) — agents never touch project.yml
# or the xcodeproj; new Swift files inside existing target folders are picked
# up by regeneration.
set -euo pipefail
cd "$(dirname "$0")/.."
/opt/homebrew/bin/xcodegen generate
