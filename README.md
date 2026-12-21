# Agent Boards for Mac

This development fork of [ExcalidrawZ](https://github.com/chocoford/ExcalidrawZ) adds a board directory, tabs and a native comments inspector. Live boards use the shared V2 engine. Local documents still use the embedded editor. The upstream AI features described below have been removed from this fork.

[Build script](tooling/build-agent-boards.sh) · [Engine release pin](tooling/agent-boards.lock)

A fresh Mac build needs Xcode, the authenticated GitHub CLI (`gh`) and a signed copy of ExcalidrawZ 3.0.1 build 122 for editor assets. Set `EXCALIDRAWZ_SOURCE_APP` if the original app is outside Applications. The build downloads `agent-boards-bridge.js` and `agent-comments.js` from the [abhirup-dev/excalidraw-engine](https://github.com/abhirup-dev/excalidraw-engine) release pinned in the lock file (currently v0.3.0) and stops unless both match the locked SHA-256 checksums. There is no engine checkout and no local engine build.

To build offline, set `AGENT_BOARDS_ASSETS` to a directory holding those two files; they get the same checksum check, and nothing is downloaded. Run `bash tooling/build-agent-boards.sh` for a local debug build, and `bash tooling/test-agent-boards-bridge.sh [asset-dir]` to check the asset step without building the app.

See the [upstream project](https://github.com/chocoford/ExcalidrawZ) for the original app. This fork retains its [MIT license](LICENSE).
