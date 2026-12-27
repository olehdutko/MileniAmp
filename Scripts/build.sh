#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
exec xcodebuild build -project MileniAmp.xcodeproj -scheme MileniAmp \
    -destination 'platform=macOS,arch=arm64' -derivedDataPath build "$@"
