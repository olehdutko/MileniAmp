#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
exec swift test --package-path Packages/RetroCore "$@"
