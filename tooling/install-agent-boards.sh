#!/bin/bash
# Install only the locally signed fork. Preserve the previous installation for rollback.
set -euo pipefail
cd "$(dirname "$0")/.."
app=".build-mac/Build/Products/Debug/Agent Boards.app"
dest="$HOME/Applications/Agent Boards.app"
identifier=dev.abhirup.agentboards
verify() {
  [[ "$(plutil -extract CFBundleIdentifier raw "$1/Contents/Info.plist")" == "$identifier" ]]
  codesign --verify --deep --strict "$1"
}
verify "$app"
mkdir -p "$HOME/Applications"
stage=$(mktemp -d "$HOME/Applications/.agent-boards-XXXXXXXX")
ditto "$app" "$stage/Agent Boards.app"
verify "$stage/Agent Boards.app"
if [[ -e "$dest" ]]; then
  verify "$dest"
  if pgrep -f "^$dest/Contents/MacOS/" >/dev/null; then
    echo "Close Agent Boards before updating." >&2
    exit 1
  fi
  mv "$dest" "$stage/previous.app"
  echo "Previous build saved at $stage/previous.app"
fi
mv "$stage/Agent Boards.app" "$dest"
verify "$dest"
echo "$dest"
