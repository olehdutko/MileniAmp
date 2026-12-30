#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
exec xcodebuild build -project MileniAmp.xcodeproj -scheme MileniAmp \
    -configuration Release -destination 'platform=macOS,arch=arm64' \
    -derivedDataPath build/Sandbox CODE_SIGN_ENTITLEMENTS=App/RetroAmp.entitlements \
    CODE_SIGN_INJECT_BASE_ENTITLEMENTS=NO RETROAMP_BOOKMARK_MODE=scoped \
    PRODUCT_BUNDLE_IDENTIFIER=local.retroamp.player.sandbox "$@"
