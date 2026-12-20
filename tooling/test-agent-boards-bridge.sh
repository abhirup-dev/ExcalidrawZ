#!/bin/bash
# Checks the bridge step of build-agent-boards.sh against a temporary target. No app build and no
# toolchain: bun is a stand-in that records the local build it was asked for.
# Usage: test-agent-boards-bridge.sh [artifact]  Also stages a real artifact against the committed lock.
set -euo pipefail
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
mkdir -p "$work/repo/tooling" "$work/out" "$work/bin"
cp tooling/build-agent-boards.sh "$work/repo/tooling/"
bridge=$work/repo/tooling/build-agent-boards.sh
chmod +x "$bridge"
target=$work/out/agent-sync.js
# A stand-in release artifact and a lock that pins it.
artifact=$work/agent-boards-bridge.js
echo 'window.agentBoardSync = {}' > "$artifact"
sum=$(shasum -a 256 "$artifact")
echo "agent-boards-bridge.js=sha256:${sum%% *}" > "$work/repo/tooling/agent-boards.lock"
# bun stand-in: records each call and writes the outfile it is given.
export STUB_LOG=$work/bun.log
printf '#!/bin/bash\necho "$PWD bun $*" >> "$STUB_LOG"\nwhile [[ $# -gt 0 ]]; do [[ $1 == --outfile ]] && echo built > "$2"; shift; done\n' > "$work/bin/bun"
chmod +x "$work/bin/bun"
export PATH=$work/bin:$PATH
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

stage 'an explicit artifact is embedded' 0 verified env AGENT_BOARDS_BRIDGE="$artifact" "$bridge" --bridge "$target"
assert 'the target is a byte-identical copy' cmp -s "$artifact" "$target"
assert 'no local build for an explicit artifact' test ! -e "$STUB_LOG"
cp "$artifact" "$work/copy.js"
rm "$target"
stage 'a copy of the artifact elsewhere is embedded' 0 verified env AGENT_BOARDS_BRIDGE="$work/copy.js" "$bridge" --bridge "$target"

# A bad explicit artifact stops the build even when an engine checkout is available.
mkdir -p "$work/engine/src/excalidrawz" "$work/excalidraw-engine/src/excalidrawz"
touch "$work/engine/src/excalidrawz/sync.js" "$work/excalidraw-engine/src/excalidrawz/sync.js"
echo ' ' >> "$work/copy.js"
echo stale > "$target"
rm -f "$STUB_LOG"
stage 'a corrupt artifact is rejected' 1 'does not match' env AGENT_BOARDS_BRIDGE="$work/copy.js" EXCALIDRAW_ENGINE="$work/engine" "$bridge" --bridge "$target"
assert 'a rejected artifact never reaches the target' test "$(cat "$target")" = stale
assert 'a corrupt artifact does not fall back to a local build' test ! -e "$STUB_LOG"
rm "$target"
stage 'a missing artifact is rejected' 1 'not a readable file' env AGENT_BOARDS_BRIDGE="$work/missing.js" "$bridge" --bridge "$target"
stage 'an empty artifact is rejected' 1 'not a readable file' env AGENT_BOARDS_BRIDGE= "$bridge" --bridge "$target"
assert 'a missing artifact leaves no target' test ! -e "$target"
mv "$work/repo/tooling/agent-boards.lock" "$work/lock"
stage 'an artifact without the lock is rejected' 1 'agent-boards.lock' env AGENT_BOARDS_BRIDGE="$artifact" "$bridge" --bridge "$target"
mv "$work/lock" "$work/repo/tooling/agent-boards.lock"

# Without an artifact the bridge is built from the engine checkout.
stage 'EXCALIDRAW_ENGINE is built' 0 'built from' env -u AGENT_BOARDS_BRIDGE EXCALIDRAW_ENGINE="$work/engine" "$bridge" --bridge "$target"
assert 'from its entry, to the target' grep -qF "$work/engine bun build src/excalidrawz/entry.ts --target browser --format iife --outfile $target" "$STUB_LOG"
rm -f "$STUB_LOG"
stage '../excalidraw-engine is built when nothing is set' 0 'built from' env -u AGENT_BOARDS_BRIDGE -u EXCALIDRAW_ENGINE "$bridge" --bridge "$target"
assert 'from the default path, ../excalidraw-engine' grep -qF "$work/excalidraw-engine bun build src/excalidrawz/entry.ts" "$STUB_LOG"
rm -f "$STUB_LOG" "$work/excalidraw-engine/src/excalidrawz/sync.js"
stage 'a missing engine is reported' 1 'Set EXCALIDRAW_ENGINE' env -u AGENT_BOARDS_BRIDGE -u EXCALIDRAW_ENGINE "$bridge" --bridge "$target"
assert 'without calling bun' test ! -e "$STUB_LOG"

if [[ -n "${1:-}" ]]; then
  stage 'the given artifact matches the committed lock' 0 verified env AGENT_BOARDS_BRIDGE="$1" tooling/build-agent-boards.sh --bridge "$work/out/committed.js"
  assert 'and is copied byte for byte' cmp -s "$1" "$work/out/committed.js"
fi
[[ $failed == 0 ]] || { echo "$failed check(s) failed." >&2; exit 1; }
echo 'All checks passed.'
