#!/bin/sh
# Builds Berth and packs it as dist/Berth.zip. With --publish, also creates the GitHub release.
# Usage: scripts/release.sh 1.0.0 [--publish]
set -eu
version=${1:?Usage: scripts/release.sh VERSION [--publish]}
cd "$(dirname "$0")/.."
build=$(mktemp -d)

xcodebuild -project Berth.xcodeproj -scheme Berth -derivedDataPath "$build" test
xcodebuild -project Berth.xcodeproj -scheme Berth -configuration Release -derivedDataPath "$build" \
    MARKETING_VERSION="$version" CURRENT_PROJECT_VERSION="$(date +%Y%m%d%H%M)" build

rm -rf dist && mkdir dist
cp -R "$build/Build/Products/Release/Berth.app" dist/
codesign --verify --deep dist/Berth.app
# ditto keeps the code signature intact; plain zip can break it.
ditto -c -k --keepParent dist/Berth.app dist/Berth.zip
echo "Built dist/Berth.zip (version $version)"

if [ "${2:-}" = "--publish" ]; then
    gh release create "v$version" dist/Berth.zip --title "Berth $version" --generate-notes
fi
