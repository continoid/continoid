#!/bin/sh
# Local and pull request checks. Keep toolchain installation outside this script.
set -eu
cd "$(dirname "$0")/.."

usage() {
    echo "Usage: ./scripts/check.sh [shared|android|macos]"
}

if [ "$#" -gt 1 ]; then
    usage >&2
    exit 2
fi

case "${1-shared}" in
    shared)
        . ./scripts/continoid/rust-env.sh
        # The Python suite skips extension tests when Node is missing.
        node --version
        "$CARGO_BIN" test --workspace --locked --manifest-path rust/Cargo.toml
        python3 -m unittest discover -s scripts/continoid/tests
        python3 -m unittest discover -s ci
        ;;
    android)
        cd android
        ./gradlew :app:lintDebug :core:discovery:lintDebug \
            :app:testDebugUnitTest :core:discovery:testDebugUnitTest :app:assembleDebug
        ;;
    macos)
        cd macos
        sh -n build-app.sh
        sh -n package-release.sh
        python3 -m py_compile create-icns.py
        plutil -lint Resources/Info.plist
        swift test -Xswiftc -warnings-as-errors
        ./build-app.sh
        ;;
    -h|--help) usage ;;
    *) usage >&2; exit 2 ;;
esac
