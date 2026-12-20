#!/bin/bash
# Local Mac build. No network fetch of editor assets, signing credentials or upstream updater.
# --bridge <file> stages only the bridge bundle, through the same code as the full build.
set -euo pipefail
cd "$(dirname "$0")/.."
engine="${EXCALIDRAW_ENGINE:-$PWD/../excalidraw-engine}"
lock=tooling/agent-boards.lock
resources=ExcalidrawZ/Resources/excalidraw-latest
derived="$PWD/.build-mac"
app="$derived/Build/Products/Debug/Agent Boards.app"
need_engine() { [[ -r "$engine/src/excalidrawz/sync.js" ]] || { echo 'Set EXCALIDRAW_ENGINE to the engine checkout.' >&2; exit 1; }; }
# AGENT_BOARDS_BRIDGE names a release artifact (agent-boards-bridge.js). It must match the lock or the
# build stops: an explicit artifact never falls back to a local build. No release is published, so the
# artifact is supplied rather than downloaded.
stage_bridge() (
  local sum expected tmp target=$1
  [[ $target == /* ]] || target="$PWD/$target"
  if [[ -z "${AGENT_BOARDS_BRIDGE+set}" ]]; then
    need_engine
    echo "Bridge: built from $engine" >&2
    cd "$engine"
    bun build src/excalidrawz/entry.ts --target browser --format iife --outfile "$target"
    return
  fi
  [[ -f "$AGENT_BOARDS_BRIDGE" && -r "$AGENT_BOARDS_BRIDGE" ]] || { echo "AGENT_BOARDS_BRIDGE is not a readable file: $AGENT_BOARDS_BRIDGE" >&2; exit 1; }
  [[ -r "$lock" ]] || { echo "Missing bridge lock: $lock" >&2; exit 1; }
  tmp=$(mktemp "$target.XXXXXXXX")
  trap 'rm -f "$tmp"' EXIT
  cp "$AGENT_BOARDS_BRIDGE" "$tmp"
  sum=$(shasum -a 256 < "$tmp")
  expected=$(sed -n 's/^agent-boards-bridge\.js=sha256://p' "$lock")
  [[ "${sum%% *}" == "$expected" ]] || { echo "AGENT_BOARDS_BRIDGE does not match $lock ($expected): $AGENT_BOARDS_BRIDGE (${sum%% *})" >&2; exit 1; }
  chmod 644 "$tmp"
  mv "$tmp" "$target"
  echo "Bridge: $AGENT_BOARDS_BRIDGE verified against $lock" >&2
)
if [[ "${1:-}" == --bridge ]]; then stage_bridge "${2:?usage: $0 --bridge <file>}"; exit; fi
# The engine checkout is still needed for the separate comments bundle.
need_engine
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
stage_bridge "$resources/agent-sync.js"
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
