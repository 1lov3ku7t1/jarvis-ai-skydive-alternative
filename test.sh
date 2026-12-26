#!/bin/zsh
# Runs the checks. Uses no network and no Claude usage.
set -e
cd "${0:A:h}"
mkdir -p build
core/build.sh build/kestrel_core_checks.a
with=(-import-objc-header core/kestrel.h build/kestrel_core_checks.a)
swiftc -swift-version 5 $with Sources/{Core,Action,Brain,Words,Service,Account}.swift Tests/main.swift -o build/checks & one=$!
swiftc -swift-version 5 $with Sources/{Core,Action,Brain,Words,Service,Account,Screen,Hands,Microphone,SecondEar,Voice,Agent,PerchView,Perch,Ghost}.swift Tests/ui/main.swift -o build/ui-checks & two=$!
wait $one; wait $two
build/checks "$PWD/Tests/fake-claude.py" & one=$!
build/ui-checks "$PWD/Tests/fake-agent.py" & two=$!
bad=0; wait $one || bad=1; wait $two || bad=1
exit $bad
