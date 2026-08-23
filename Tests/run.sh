#!/bin/bash
# Runs Teli's ranking-logic tests.
#
# The ranking core is pure Foundation, so these run with the plain Swift
# toolchain — no Xcode, no simulator, no test host, about a second end to end.
set -euo pipefail

cd "$(dirname "$0")/.."
BIN="$(mktemp -d)/telitests"

swiftc -O -o "$BIN" \
    Teli/Models/Taxonomy.swift \
    Teli/Ranking/ScoreCalculator.swift \
    Teli/Ranking/RankingSession.swift \
    Teli/Services/ImportParser.swift \
    Teli/Services/SearchResult.swift \
    Teli/Services/TitleMatcher.swift \
    Tests/main.swift

"$BIN"
