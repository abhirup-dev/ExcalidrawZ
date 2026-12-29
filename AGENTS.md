# Agent Instructions — Agent Boards for Mac

This repository is a slim, independent macOS fork of [chocoford/ExcalidrawZ](https://github.com/chocoford/ExcalidrawZ) (forked from `v3.0.1`). It serves two jobs and nothing else:

1. **Local `.excalidraw` viewer & editor** — Home (search + Recently Visited previews), My Files, Linked Storage (local folders), QuickLook previews, Finder `.excalidraw` open-in-place, and local export.
2. **Agent Boards live client** — Live V2 board directory, tabs, and native comments inspector backed by [`abhirup-dev/excalidraw-engine`](https://github.com/abhirup-dev/excalidraw-engine).

## Repository Layout

| Path | Purpose |
|---|---|
| `ExcalidrawZ/` | macOS SwiftUI app source, embedded editor bridge, local file & live board UI |
| `Config/` | `AgentBoards-Info.plist` (`dev.abhirup.agentboards`, `.excalidraw` document types) and entitlements |
| `QuickLookPreviewExtension/` | macOS QuickLook preview extension for `.excalidraw` files |
| `tooling/` | Build (`build-agent-boards.sh`), bridge check (`test-agent-boards-bridge.sh`), install (`install-agent-boards.sh`), and engine asset pin (`agent-boards.lock`) |
| `docs/` | Fork maintenance notes, including deliberately removed/disabled upstream features |

## Upstream Upgrades (Read Before Cherry-Picking)

Several upstream ExcalidrawZ product features (Collaboration, Sparkle auto-updates, Subscriptions/Paywall, AI/BYOK, upstream MCP, third-party Cloud Storage, Tips/What's New, upstream publishing/branding, and default-enabled iCloud sync) have been **deliberately removed or disabled** in this fork.

**See [docs/upstream-disabled.md](docs/upstream-disabled.md) before upgrading or cherry-picking from upstream.** Never bulk-merge upstream `main` into this fork; cherry-pick only targeted macOS / local-file fixes and verify none of the disabled upstream features or dependencies are reintroduced.

## Build & Verification

- Keep changes local unless explicitly asked to commit, push, or install over `/Applications`.
- Engine bridge assets (`agent-boards-bridge.js` and `agent-comments.js`) are pinned by SHA-256 in `tooling/agent-boards.lock` (do not depend on a sibling engine checkout). Check `.bun-version` when running Bun tooling.
- Verify bridge assets:
  ```bash
  bash tooling/test-agent-boards-bridge.sh
  ```
- Build the debug Mac app (use `-skipPackagePluginValidation` in non-interactive shells):
  ```bash
  bash tooling/build-agent-boards.sh -skipPackagePluginValidation
  ```
- Validate plist / project edits with `plutil -lint ExcalidrawZ.xcodeproj/project.pbxproj Config/AgentBoards-Info.plist ExcalidrawZ/Info.plist`.

## Issue Tracking

This repository uses Beads (`bd`, prefix `abz`) for durable task tracking. Keep local `.beads/` sync explicit (`bd dolt push/pull`) only when requested.
