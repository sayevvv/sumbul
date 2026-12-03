#!/usr/bin/env bash
# Runs the unit tests. With only the Command Line Tools installed (no Xcode), swift-testing lives outside
# the default search paths, so point the compiler and the loader at it.
set -euo pipefail
CLT="/Library/Developer/CommandLineTools/Library/Developer"
if [[ -d "${CLT}/Frameworks/Testing.framework" ]] && ! xcode-select -p | grep -q "Xcode"; then
    exec swift test \
        -Xswiftc -F"${CLT}/Frameworks" \
        -Xlinker -F"${CLT}/Frameworks" \
        -Xlinker -rpath -Xlinker "${CLT}/Frameworks" \
        -Xlinker -rpath -Xlinker "${CLT}/usr/lib" "$@"
fi
exec swift test "$@"
