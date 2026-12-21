#!/bin/bash
# Checks the engine asset step of build-agent-boards.sh against a temporary target. No network, no app
# build and no toolchain: curl is a stand-in that records the release download it was asked for.
# Usage: test-agent-boards-bridge.sh [asset-dir]  Also stages a real asset directory against the committed lock.
set -euo pipefail
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
mkdir -p "$work/repo/tooling" "$work/out" "$work/bin" "$work/release" "$work/assets"
cp tooling/build-agent-boards.sh "$work/repo/tooling/"
build=$work/repo/tooling/build-agent-boards.sh
chmod +x "$build"
target=$work/out
lock=$work/repo/tooling/agent-boards.lock
# Stand-in release assets and a lock that pins them.
echo 'window.agentBoardSync = {}' > "$work/release/agent-boards-bridge.js"
echo 'window.agentComments = {}' > "$work/release/agent-comments.js"
cp "$work/release/"* "$work/assets/"
sum() { local s; s=$(shasum -a 256 < "$1"); echo "${s%% *}"; }
writelock() {
  printf 'repo=example/engine\nrelease=v9.9.9\nagent-boards-bridge.js=sha256:%s\nagent-comments.js=sha256:%s\n' \
    "$(sum "$work/release/agent-boards-bridge.js")" "$(sum "$work/release/agent-comments.js")" > "$lock"
}
writelock
# Exercise both anonymous release downloads without a network connection.
export STUB_LOG=$work/curl.log RELEASE_DIR=$work/release
cat > "$work/bin/curl" <<'STUB'
#!/bin/bash
echo "$*" >> "$STUB_LOG"
[[ -z "${FETCH_FAIL:-}" ]] || exit 1
while [[ $1 != -o && $# -gt 0 ]]; do shift; done
cp "$RELEASE_DIR/${3##*/}" "$2"
STUB
chmod +x "$work/bin/curl"
export PATH=$work/bin:$PATH
unset AGENT_BOARDS_ASSETS EXCALIDRAW_ENGINE AGENT_BOARDS_BRIDGE
failed=0
# assert <description> <command...>
assert() { local desc=$1; shift; if "$@" >/dev/null 2>&1; then echo "ok   $desc"; else echo "FAIL $desc" >&2; failed=$((failed + 1)); fi; }
# stage <description> <exit status> <message> <command...>: runs one staging attempt.
stage() {
  local desc=$1 want=$2 note=$3 status
  shift 3
  set +e; out=$("$@" 2>&1); status=$?; set -e
  if [[ $status == "$want" && $out == *"$note"* ]]; then echo "ok   $desc"; else echo "FAIL $desc: want exit $want and '$note', got exit $status: $out" >&2; failed=$((failed + 1)); fi
}
staged() { cmp -s "$work/release/agent-boards-bridge.js" "$target/agent-sync.js" && cmp -s "$work/release/agent-comments.js" "$target/agent-comments.js"; }

# Release download.
stage 'the locked release is downloaded and verified' 0 verified "$build" --assets "$target"
assert 'the bridge becomes agent-sync.js, comments keeps its name' staged
for name in agent-boards-bridge.js agent-comments.js; do
  assert "download $name from locked release" grep -qF "https://github.com/example/engine/releases/download/v9.9.9/$name" "$STUB_LOG"
done
echo 'tampered' > "$work/release/agent-comments.js"
rm -rf "$target"; mkdir "$target"
echo stale > "$target/agent-sync.js"
stage 'a release asset that differs from the lock is rejected' 1 'agent-comments.js does not match' "$build" --assets "$target"
assert 'a rejected release writes neither file' test "$(cat "$target/agent-sync.js")" = stale -a ! -e "$target/agent-comments.js"
echo 'window.agentComments = {}' > "$work/release/agent-comments.js"
rm -rf "$target"; mkdir "$target"
stage 'a failed download is reported' 1 'Could not download' env FETCH_FAIL=1 "$build" --assets "$target"
assert 'and leaves no files' test -z "$(ls "$target")"

# Offline asset directory: same verification, no download.
rm -f "$STUB_LOG"
stage 'an offline asset directory is embedded' 0 verified env AGENT_BOARDS_ASSETS="$work/assets" "$build" --assets "$target"
assert 'the offline files are copied byte for byte' staged
assert 'without calling curl' test ! -e "$STUB_LOG"
echo ' ' >> "$work/assets/agent-boards-bridge.js"
rm -rf "$target"; mkdir "$target"
stage 'a corrupt offline bridge is rejected' 1 'agent-boards-bridge.js does not match' env AGENT_BOARDS_ASSETS="$work/assets" "$build" --assets "$target"
assert 'it never falls back to a download' test ! -e "$STUB_LOG"
assert 'and writes nothing' test -z "$(ls "$target")"
cp "$work/release/agent-boards-bridge.js" "$work/assets/"
rm "$work/assets/agent-comments.js"
stage 'a missing offline asset is rejected' 1 'Missing engine asset' env AGENT_BOARDS_ASSETS="$work/assets" "$build" --assets "$target"
stage 'a missing offline directory is rejected' 1 'not a directory' env AGENT_BOARDS_ASSETS="$work/nope" "$build" --assets "$target"
assert 'neither writes anything' test -z "$(ls "$target")"
stage 'an empty offline variable means the release' 0 verified env AGENT_BOARDS_ASSETS= "$build" --assets "$target"

# The lock is required and must be complete.
rm -rf "$target"; mkdir "$target"
mv "$lock" "$work/lock"
stage 'a missing lock is rejected' 1 'agent-boards.lock' "$build" --assets "$target"
grep -v '^agent-comments.js=' "$work/lock" > "$lock"
stage 'a lock without a checksum is rejected' 1 'no checksum for agent-comments.js' "$build" --assets "$target"
mv "$work/lock" "$lock"

# No local engine checkout is consulted, even when one is present.
mkdir -p "$work/excalidraw-engine/src/excalidrawz"
touch "$work/excalidraw-engine/src/excalidrawz/sync.js"
rm -f "$STUB_LOG"
echo 'tampered' > "$work/release/agent-comments.js"
stage 'a sibling engine checkout and EXCALIDRAW_ENGINE are ignored' 1 'does not match' env EXCALIDRAW_ENGINE="$work/excalidraw-engine" "$build" --assets "$target"
assert 'the release is still what is checked' grep -qF 'releases/download/' "$STUB_LOG"
assert 'the script has no engine checkout path' test -z "$(grep -n -E 'EXCALIDRAW_ENGINE|bun build|excalidraw-engine' "$build")"

if [[ -n "${1:-}" ]]; then
  stage 'the given directory matches the committed lock' 0 verified env AGENT_BOARDS_ASSETS="$1" tooling/build-agent-boards.sh --assets "$work/committed"
  assert 'and is copied byte for byte' cmp -s "$1/agent-boards-bridge.js" "$work/committed/agent-sync.js"
fi
[[ $failed == 0 ]] || { echo "$failed check(s) failed." >&2; exit 1; }
echo 'All checks passed.'
