#!/bin/bash
# Replays a saved Power.log through the engine and runs the checks.  Usage: ./run-tests.sh path/to/Power.log
set -eu
cd "$(dirname "$0")"
LOG="${1:?usage: ./run-tests.sh path/to/Power.log}"
/usr/bin/xcrun swiftc -O -swift-version 5 Sources/Model.swift Sources/Advisor.swift Sources/Follower.swift Sources/XPoster.swift Sources/CardData.swift Tests/main.swift -o /tmp/wildcoach-selftest
/tmp/wildcoach-selftest "$LOG" "${@:2}"
