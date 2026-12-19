//
//  CompactExcalidrawBottomToolbarContent.swift
//  ExcalidrawZ
//
//  Created by Codex on 2026/06/07.
//

#if os(iOS)
import SwiftUI
import SwiftyAlert
import UniformTypeIdentifiers
import PhotosUI

import ChocofordUI
import SFSafeSymbols
import UIKit

struct CompactExcalidrawBottomToolbarContent: ToolbarContent {
    @Environment(\.containerHorizontalSizeClass) private var containerHorizontalSizeClass
    @Environment(\.containerSize) private var containerSize

    @Environment(AppPreference.self) private var appPreference
    @Environment(FileState.self) private var fileState
    @Environment(ToolState.self) private var toolState
    @Environment(LayoutState.self) private var layoutState

    var body: some ToolbarContent {
        ToolbarItemGroup(placement: .bottomBar) {
            if fileState.currentActiveFile != nil {
                if toolState.inDragMode {
                    compactDragModeControls
                } else if let activatedTool = toolState.activatedTool, activatedTool != .cursor {
                    activeToolControls(activatedTool)
                } else {
                    cursorToolControls
                }
            }
        }
    }

    @ViewBuilder
    private func activeToolControls(_ activatedTool: ExcalidrawTool) -> some View {
        activeToolLockButton

        Spacer(minLength: 0)

        Text(activatedTool.localization)
            .frame(maxWidth: .infinity, alignment: .center)

        Spacer(minLength: 0)

        Button {
            if activatedTool == .arrow {
                Task {
                    try? await toolState.excalidrawWebCoordinator?.toggleToolbarAction(key: "\u{1B}")
                }
            }
            toolState.setActivedTool(.cursor)
        } label: {
            Label(.localizable(.generalButtonCancel), systemSymbol: .checkmark)
        }
        .modernButtonStyle(style: .glassProminent, shape: .circle)
    }

    @ViewBuilder
    private var activeToolLockButton: some View {
        Button {
            toolState.toggleToolLock()
        } label: {
            if #available(iOS 17.0, *) {
                Image(systemSymbol: toolState.isToolLocked ? .lock : .lockOpen)
                    .font(.system(size: 14, weight: .medium))
                    .frame(width: 28, height: 28)
                    .contentShape(Rectangle())
                    .contentTransition(.symbolEffect(.replace))
            } else {
                Image(systemSymbol: toolState.isToolLocked ? .lock : .lockOpen)
                    .font(.system(size: 14, weight: .medium))
                    .frame(width: 28, height: 28)
                    .contentShape(Rectangle())
            }
        }
        .foregroundStyle(toolState.isToolLocked ? Color.accentColor : Color.primary)
        .help("\(String(localizable: .toolbarButtonLockToolHelp)) - Q")
        .accessibilityLabel(Text(localizable: .toolbarButtonLockToolLabel))
        .animation(.default, value: toolState.isToolLocked)
    }

    @ViewBuilder
    private var cursorToolControls: some View {
        HStack(spacing: 20) {
            Button {
                toolState.setActivedTool(.freedraw)
            } label: {
                Label(.localizable(.toolbarDraw), systemSymbol: .pencilAndOutline)
            }

            Spacer()

            Menu {
                shapeAndToolMenuItems
            } label: {
                if toolState.activatedTool == .cursor {
                    Label(.localizable(.toolbarShapesAndTools), systemSymbol: .squareOnCircle)
                } else {
                    activeShape()
                        .foregroundStyle(Color.accentColor)
                }
            }
            .menuOrder(.fixed)

            Spacer()

            ExcalidrawToolbarMoreToolsMenu()

            Spacer()

            if toolState.activatedTool == .cursor {
                if let coordinator = toolState.excalidrawWebCoordinator {
                    CursorModeTrailingButton(coordinator: coordinator) {
                        exitCompactEditMode()
                    }
                } else {
                    Button {
                        exitCompactEditMode()
                    } label: {
                        Text(.localizable(.generalButtonDone))
                    }
                }
            } else {
                Button {
                    toolState.setActivedTool(.cursor)
                } label: {
                    Text(.localizable(.generalButtonCancel))
                }
            }
        }
    }

    private func exitCompactEditMode() {
        let coordinator = toolState.excalidrawWebCoordinator
        Task { @MainActor in
            try? await coordinator?.clearPreviousSelection()
            toolState.setActivedTool(.hand)
        }
    }

    @ViewBuilder
    private var compactDragModeControls: some View {
        compactStatusBar
        
        Spacer(minLength: 0)

        ViewThatFits(in: .horizontal) {
            compactExpandedInspectorControls
            compactCollapsedInspectorControls
        }

        Spacer(minLength: 0)
        
        compactEditButton
    }

    @ViewBuilder
    private var compactExpandedInspectorControls: some View {
        HStack(spacing: 8) {
            compactInspectorTabButton(
                tab: .preference,
                icon: .sliderHorizontal3,
                title: String(localizable: .canvasPreferencesTitle)
            )
            compactInspectorTabButton(
                tab: .search,
                icon: .magnifyingglass,
                title: String(localizable: .searchButtonTitle)
            )
            .keyboardShortcut("f", modifiers: .command)
            compactInspectorTabButton(
                tab: .library,
                icon: .book,
                title: String(localizable: .librariesTitle)
            )
            compactInspectorTabButton(
                tab: .history,
                icon: .clockArrowCirclepath,
                title: String(localizable: .checkpoints)
            )
            compactInspectorTabButton(
                tab: .presentation,
                icon: .play,
                title: String(localizable: .presentationTitle)
            )
        }
        .fixedSize(horizontal: true, vertical: false)
    }

    @ViewBuilder
    private var compactCollapsedInspectorControls: some View {
        HStack(spacing: 20) {
            compactInspectorTabButton(
                tab: .library,
                icon: .book,
                title: String(localizable: .librariesTitle)
            )
            compactInspectorTabsMenu()
        }
        .padding(.horizontal, 16)
    }

    @ViewBuilder
    private var compactStatusBar: some View {
        if let activeFile = fileState.currentActiveFile {
            FileICloudSyncStatusIndicator(file: activeFile)
                .frame(width: 28, height: 28)
        }
    }

    @ViewBuilder
    private var compactEditButton: some View {
        Button {
            if case .file(let file) = fileState.currentActiveFile, file.inTrash {
                layoutState.isResotreAlertIsPresented.toggle()
            } else {
                toolState.setActivedTool(.cursor)
            }
        } label: {
            Label(.localizable(.toolbarEdit), systemSymbol: .pencil)
                .labelStyle(.iconOnly)
                .frame(width: 28, height: 28)
        }
        .modernButtonStyle(style: .glassProminent, size: .small, shape: .circle)
        .help(String(localizable: .toolbarEdit))
    }

    @ViewBuilder
    private func compactInspectorTabButton(
        tab: LayoutState.InspectorTab,
        icon: SFSymbol,
        title: String,
        action: (() -> Void)? = nil
    ) -> some View {
        let isDisabled = compactInspectorTabIsDisabled(tab)
        let isActive = compactInspectorTabIsActive(tab)

        Button {
            guard !isDisabled else { return }
            if let action {
                action()
            } else {
                layoutState.toggleInspector(tab)
            }
        } label: {
            Label(title, systemSymbol: icon)
                .labelStyle(.iconOnly)
                .font(.system(size: 16))
                .foregroundStyle(isActive ? Color.accentColor : Color.primary)
        }
        .help(title)
        .opacity(isDisabled && !isActive ? 0.55 : 1)
        .allowsHitTesting(!isDisabled)
    }

    @ViewBuilder
    private func compactInspectorTabsMenu() -> some View {
        Menu {
            compactInspectorTabMenuButton(
                tab: .preference,
                icon: .sliderHorizontal3,
                title: String(localizable: .canvasPreferencesTitle)
            )
            compactInspectorTabMenuButton(
                tab: .search,
                icon: .magnifyingglass,
                title: String(localizable: .searchButtonTitle)
            )
            .keyboardShortcut("f", modifiers: .command)
            compactInspectorTabMenuButton(
                tab: .history,
                icon: .clockArrowCirclepath,
                title: String(localizable: .checkpoints)
            )
            compactInspectorTabMenuButton(
                tab: .presentation,
                icon: .play,
                title: String(localizable: .presentationTitle)
            )
        } label: {
            Label(.localizable(.generalButtonMore), systemSymbol: .ellipsis)
                .labelStyle(.iconOnly)
                .font(.system(size: 16))
                .foregroundStyle(compactCollapsedInspectorTabsContainActive ? Color.accentColor : Color.primary)
        }
            .fixedSize()
            .menuIndicator(.hidden)
            .help(String(localizable: .generalButtonMore))
        .menuOrder(.fixed)
    }

    @ViewBuilder
    private func compactInspectorTabMenuButton(
        tab: LayoutState.InspectorTab,
        icon: SFSymbol,
        title: String
    ) -> some View {
        let isDisabled = compactInspectorTabIsDisabled(tab)
        Button {
            guard !isDisabled else { return }
            layoutState.toggleInspector(tab)
        } label: {
            Label(title, systemSymbol: icon)
        }
        .disabled(isDisabled)
    }

    private var compactCollapsedInspectorTabsContainActive: Bool {
        [LayoutState.InspectorTab.preference, .search, .history, .presentation].contains { tab in
            compactInspectorTabIsActive(tab)
        }
    }

    private func compactInspectorTabIsDisabled(_ tab: LayoutState.InspectorTab) -> Bool {
        switch tab {
            case .history:
                return fileState.currentActiveFile == nil
            default:
                return false
        }
    }

    private func compactInspectorTabIsActive(_ tab: LayoutState.InspectorTab) -> Bool {
        return layoutState.isInspectorPresented && layoutState.activeInspectorTab == tab
    }

    private var usesCompactIOSBottomToolbar: Bool {
        ExcalidrawToolbarLayoutPolicy.usesCompactIOSBottomToolbar(
            horizontalSizeClass: containerHorizontalSizeClass,
            containerWidth: containerSize.width
        )
    }

    @ViewBuilder
    private var shapeAndToolMenuItems: some View {
        ForEach(compactShapeAndToolMenuTools, id: \.self) { tool in
            Button {
                toolState.setActivedTool(tool)
            } label: {
                toolMenuLabel(tool)
            }
        }
    }

    private var compactShapeAndToolMenuTools: [ExcalidrawTool] {
        appPreference.toolbarToolOrder.tools.filter { tool in
            switch tool {
                case .cursor, .freedraw, .hand, .lasso:
                    false
                default:
                    true
            }
        }
    }

    @ViewBuilder
    private func activeShape() -> some View {
        if let tool = toolState.activatedTool,
           tool != .cursor {
            toolMenuLabel(tool)
        } else {
            Label(.localizable(.toolbarShapes), systemSymbol: .squareOnCircle)
        }
    }

    @ViewBuilder
    private func toolMenuLabel(_ tool: ExcalidrawTool) -> some View {
        Label {
            Text(tool.localization)
        } icon: {
            Image(systemSymbol: tool.menuSystemSymbol)
        }
    }
}

struct CompactExcalidrawBottomToolbarStateModifier: ViewModifier {
    @Environment(\.containerHorizontalSizeClass) private var containerHorizontalSizeClass
    @Environment(\.containerSize) private var containerSize
    @Environment(\.alertToast) private var alertToast

    @Environment(FileState.self) private var fileState
    @Environment(ToolState.self) private var toolState
    @Environment(LayoutState.self) private var layoutState
    @Environment(LockedContentStateStore.self) private var lockedContentState

    private var usesCompactIOSBottomToolbar: Bool {
        ExcalidrawToolbarLayoutPolicy.usesCompactIOSBottomToolbar(
            horizontalSizeClass: containerHorizontalSizeClass,
            containerWidth: containerSize.width
        )
    }

    func body(content: Content) -> some View {
        content
            .watch(value: toolState.activatedTool) { newValue in
                guard usesCompactIOSBottomToolbar else { return }
                syncActiveTool(newValue)
            }
    }

    private func syncActiveTool(_ newValue: ExcalidrawTool?) {
        if newValue == nil {
            toolState.setActivedTool(.cursor)
        }

        guard let tool = newValue else { return }
        let webCoordinator = toolState.excalidrawWebCoordinator

        guard tool != webCoordinator?.lastTool else { return }
        Task {
            do {
                try await toolState.toggleTool(tool)
            } catch {
                alertToast(error)
            }
        }
    }
}
#endif
