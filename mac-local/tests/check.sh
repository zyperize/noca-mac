#!/bin/bash
set -eu
cd "$(dirname "$0")/../.."
mkdir -p .cache
swiftc -module-cache-path "$PWD/.cache/swift" -D TESTING mac-local/Swift/{App,Actions,Apps,Browser,Files,Flights,Performance,Safari,Handoff,Router,Skills,Onboarding,ModelSettings,Permissions,Tutorial,Vision,Remote,Typing,Overlay,Menu,Agent,Home}.swift mac-local/tests/Checks.swift -o .cache/mac-check
.cache/mac-check
