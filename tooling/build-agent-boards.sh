#!/bin/bash
# Local Mac build. No network fetch of editor assets, signing credentials or upstream updater.
set -euo pipefail
cd "$(dirname "$0")/.."
engine="${EXCALIDRAW_ENGINE:-$PWD/../excalidraw-engine}"
resources=ExcalidrawZ/Resources/excalidraw-latest
derived="$PWD/.build-mac"
app="$derived/Build/Products/Debug/Agent Boards.app"
[[ -r "$engine/src/excalidrawz/sync.js" ]] || { echo 'Set EXCALIDRAW_ENGINE to the engine checkout.' >&2; exit 1; }
if [[ ! -e "$resources" ]]; then
  sourceApp="${EXCALIDRAWZ_SOURCE_APP:-/Applications/ExcalidrawZ.app}"
  [[ "$(plutil -extract CFBundleVersion raw "$sourceApp/Contents/Info.plist")" == 122 ]] || { echo 'Expected ExcalidrawZ 3.0.1 build 122.' >&2; exit 1; }
  codesign --verify --deep --strict "$sourceApp"
  ditto "$sourceApp/Contents/Resources/excalidraw-latest" "$resources"
fi
[[ "$(plutil -extract version raw "$resources/version.json")" == "2026-11-30T05:05:03Z-b25c05669" ]] || { echo 'Editor has changed. Verify the JavaScript bridge first.' >&2; exit 1; }
if [[ ! -f Config/Secrets.plist ]]; then
  plutil -create xml1 Config/Secrets.plist
  plutil -insert COLLAB_URL -string https://example.invalid Config/Secrets.plist
fi
bun build "$engine/src/excalidrawz/entry.ts" --target browser --format iife --outfile "$resources/agent-sync.js"
bun build "$engine/client/annotations/comments.ts" --target browser --format iife --outfile "$resources/agent-comments.js"
xcodebuild -project ExcalidrawZ.xcodeproj -scheme ExcalidrawZ -configuration Debug \
  -destination "platform=macOS,arch=$(uname -m)" -derivedDataPath "$derived" \
  -onlyUsePackageVersionsFromResolvedFile "$@" CODE_SIGN_IDENTITY=- DEVELOPMENT_TEAM= build
cmp "$resources/agent-comments.js" "$app/Contents/Resources/excalidraw-latest/agent-comments.js"
cmp "$resources/agent-sync.js" "$app/Contents/Resources/excalidraw-latest/agent-sync.js"
codesign --verify --deep --strict "$app"
if grep -Ei 'LLMKit|LLMCore' ExcalidrawZ.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved; then
  echo 'Unexpected AI dependency in the package graph.' >&2
  exit 1
fi
echo "$app"
