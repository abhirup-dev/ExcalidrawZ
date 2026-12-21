#!/bin/bash
# Local Mac build. No network fetch of editor assets, signing credentials or upstream updater.
# Engine assets come from the locked engine GitHub release, or from AGENT_BOARDS_ASSETS: a
# directory holding agent-boards-bridge.js and agent-comments.js. Both must match tooling/agent-boards.lock
# before anything is written; there is no local engine build and no fallback.
# --assets <dir> stages only the engine assets (agent-sync.js, agent-comments.js), through the same code as the full build.
set -euo pipefail
cd "$(dirname "$0")/.."
lock=tooling/agent-boards.lock
resources=ExcalidrawZ/Resources/excalidraw-latest
derived="$PWD/.build-mac"
app="$derived/Build/Products/Debug/Agent Boards.app"
lockvalue() { sed -n "s/^$1=//p" "$lock"; }
stage_assets() (
  local dir=$1 src name sum expected tmp repo release
  [[ $dir == /* ]] || dir="$PWD/$dir"
  [[ -r "$lock" ]] || { echo "Missing engine lock: $lock" >&2; exit 1; }
  tmp=$(mktemp -d)
  trap 'rm -rf "$tmp"' EXIT
  if [[ -n "${AGENT_BOARDS_ASSETS:-}" ]]; then
    src=$AGENT_BOARDS_ASSETS
    [[ -d "$src" ]] || { echo "AGENT_BOARDS_ASSETS is not a directory: $src" >&2; exit 1; }
  else
    repo=$(lockvalue repo); release=$(lockvalue release)
    [[ -n "$repo" && -n "$release" ]] || { echo "$lock needs repo and release." >&2; exit 1; }
    src=$tmp/release
    mkdir "$src"
    for name in agent-boards-bridge.js agent-comments.js; do
      curl -fsSL --retry 2 -o "$src/$name" "https://github.com/$repo/releases/download/$release/$name" \
        || { echo "Could not download $repo $release/$name." >&2; exit 1; }
    done
  fi
  # Verify both assets before writing either.
  for name in agent-boards-bridge.js agent-comments.js; do
    [[ -f "$src/$name" && -r "$src/$name" ]] || { echo "Missing engine asset: $src/$name" >&2; exit 1; }
    expected=$(lockvalue "$name"); expected=${expected#sha256:}
    [[ -n "$expected" ]] || { echo "$lock has no checksum for $name." >&2; exit 1; }
    cp "$src/$name" "$tmp/$name"
    sum=$(shasum -a 256 < "$tmp/$name")
    [[ "${sum%% *}" == "$expected" ]] || { echo "$name does not match $lock ($expected): $src/$name (${sum%% *})" >&2; exit 1; }
    chmod 644 "$tmp/$name"
  done
  mkdir -p "$dir"
  mv "$tmp/agent-boards-bridge.js" "$dir/agent-sync.js"
  mv "$tmp/agent-comments.js" "$dir/agent-comments.js"
  echo "Engine assets: ${AGENT_BOARDS_ASSETS:-$(lockvalue repo) $(lockvalue release)} verified against $lock" >&2
)
if [[ "${1:-}" == --assets ]]; then stage_assets "${2:?usage: $0 --assets <dir>}"; exit; fi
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
stage_assets "$resources"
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
