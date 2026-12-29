# Deliberately Removed & Disabled Upstream Features

This fork of [chocoford/ExcalidrawZ](https://github.com/chocoford/ExcalidrawZ) (forked from `v3.0.1`) is maintained as a slim, independent macOS app for local `.excalidraw` files and live Agent Boards.

**Caution when upgrading from upstream:** Never bulk-merge upstream `main` or release tags into this fork. Upstream commits frequently touch removed subsystems, re-add stripped SPM dependencies, or add unrelated platform code (such as `Windows/`). Only cherry-pick targeted macOS / local-file fixes, and verify against this document before finishing.

---

## 1. Deliberately Removed Features

Do **not** reintroduce these when cherry-picking upstream fixes:

| Feature / Area | What Was Removed | Watch Out For on Upstream Upgrades |
|---|---|---|
| **Collaboration** | Sidebar `Collaboration` row, `Sidebar/Collaboration/`, `ExcalidrawView/Collaboration/`, `CollaborationHome/`, `CompactCollaborationHomeView`, `CollaboratorsList`, `CollabRoomIDCoder`, `excalidrawz://collab` URLs, collaboration search/recents, Share room-invite UI, `NewRoomModifier`. | Upstream fixes in `GroupListView`, `HomeView`, `ShareView`, `Content+OpenFromURL`, and `Content+Searchable` often reference collaboration cases or sheets. |
| **Sparkle Auto-Updater** | `ExcalidrawZ/Sparkle/`, `Check for Updates` menu & General Settings UI, all `SU*` keys (`SUFeedURL`, `SUPublicEDKey`, `SUEnableInstallerLauncherService`, `SUEnableAutomaticChecks`) from plists, and the Sparkle SPM dependency. | Upstream Info.plist diffs and `project.pbxproj` updates may re-add Sparkle keys or feed URLs pointing to Chocoford's releases. |
| **Subscriptions / Paywall / StoreKit** | `ExcalidrawZ/Subscription/`, `Store.storekit`, `SettingsPlanButton`, `PresentationWelcomeView`, `StoreKitConfigurationFileReference` in the scheme, and all `Store.shared` / `PaywallModifier` / entitlement checks. | Everything retained in this fork must stay ungated; drop any `canUse*`, `Store.shared`, or paywall modifiers from cherry-picked views. |
| **AI Chat & BYOK** | Upstream AI Chat, BYOK provider setup, billing/routing state, and AI tips. | Upstream `v3.1.x+` has heavy AI/BYOK/iPad sheet churn; skip all AI/BYOK commits. |
| **Upstream MCP Server & Settings** | `Settings/MCPSettings/`, `Utils/MCP/`, MCP Settings tab, `ExcalidrawZMCPServerController` startup hook, `ExcalidrawMCPAppBridge`, `MCPFileAccessGuard`. | Upstream integrates MCP with AI settings and `Hide My Files`; strip MCP guards/hooks when porting local-file fixes. |
| **Third-Party Cloud Storage & MSAL** | Box, Dropbox, Google Drive, OneDrive, and WebDAV providers under `Persistence/CloudStorage/`, OAuth/MSAL SPM dependency & plist keys, `CloudStorageSettingsView`, Google Drive banners/buttons, cloud folder pickers/conflict sheets, and cloud provider tests. | Only local `Linked Storage` folders are supported. Skip cloud-provider commits and drop any `CloudStorage*` UI references in sidebar/file-row patches. |
| **Home Tips & What's New** | `FeatureDiscoveryTips.swift`, `HomeTipsSection.swift`, all `ContentView+/Detail/Home/Components/Tips/*` cards, `components/WhatsNew/`, `.toggleWhatsNewSheet`, reset-tips settings, and the `MarkdownUI` (`NetworkImage`, `swift-cmark`) SPM packages. | Upstream version bumps (`v3.1.0`, `v3.1.1`, etc.) add new What's New views and tip cards; always omit them. |
| **Upstream Branding, Marketing & Publishing** | `"Welcome to ExcalidrawZ"` Home heading → `"Agent Boards"`, Chocoford/ICP/App Store/privacy/terms links in `AboutView`, `.firebaserc`, `ExcalidrawZRelease.command`, `ci_scripts/`, and upstream README marketing assets. | Keep `Agent Boards` branding and MIT fork attribution; never re-add upstream release/Firebase/App Store publishing scripts. |
| **Windows / iOS-Only Expansion** | Upstream added a full `Windows/` port and iOS/iPad-specific UI after `v3.0.1`. | Skip `Windows/` and iPad/iOS-only commits entirely. |

---

## 2. Deliberately Disabled (Kept Inert for Compatibility)

These pieces remain in the codebase on purpose so existing local CoreData databases and migrations stay safe, while their upstream behavior stays off:

| Piece | Current State | Why Kept / Upgrade Caution |
|---|---|---|
| **iCloud / CloudKit Sync (`DisableCloudSync`)** | `ExcalidrawZ/ExcalidrawZApp.swift` registers `DisableCloudSync = true` by default for `dev.abhirup.agentboards`. CoreData `NSPersistentCloudKitContainer` wiring remains intact. | Removing CloudKit container wiring risks breaking local CoreData store loading. Keep `DisableCloudSync` defaulted to `true` and do not enable background iCloud sync by default. |
| **CoreData Schema Entities (`CollaborationFile`, migrations)** | Retained in `Model.xcdatamodeld` along with existing migrations (`1_ExtractMediaItems`, `2_MoveContentToICloudDrive`). | Required so existing local stores open without migration crashes. Do not delete schema entities without a tested CoreData migration plan. |
| **Minimal `Persistence/CloudStorage` Core Types** | Core model/store stubs remain so `FileState` and `ExcalidrawDocumentSyncController` stay low-churn, with `CloudStorageBootstrap.registerConfiguredProviders()` intentionally a **no-op** and zero UI entry points. | When porting upstream `FileState` or `LinkedStorage` fixes, ensure `CloudStorageBootstrap` stays a no-op and no cloud provider UI or OAuth flows are wired back in. |

---

## 3. Upstream Cherry-Pick Checklist

Before finishing any upstream cherry-pick or upgrade:

1. **No removed subsystems restored**: Verify none of `Sparkle/`, `Subscription/`, `Sidebar/Collaboration/`, `ExcalidrawView/Collaboration/`, `Settings/MCPSettings/`, `Utils/MCP/`, `components/WhatsNew/`, `HomeTipsSection.swift`, or third-party `Persistence/CloudStorage/{Box,Dropbox,GoogleDrive,OneDrive,WebDAV}` were recreated.
2. **No stripped SPM packages restored**: Confirm `Package.resolved` and `project.pbxproj` do not re-add `Sparkle`, `MSAL`, `MarkdownUI`, `NetworkImage`, or `swift-cmark`.
3. **Plist integrity**: Confirm `Config/AgentBoards-Info.plist` has zero `SU*`/OAuth/MSAL keys and retains `CFBundleDocumentTypes` for `.excalidraw`, `.excalidraw.png`, `.excalidraw.svg`, and `.excalidrawlib`.
4. **Finder file-open intact**: Confirm `ExcalidrawZ/AppDelegate.swift` does not reintroduce no-op `application(_:openFile…)` stubs that swallow SwiftUI `.onOpenURL` events.
5. **Build & bridge checks pass**: Run `bash tooling/test-agent-boards-bridge.sh` and `bash tooling/build-agent-boards.sh -skipPackagePluginValidation`.
