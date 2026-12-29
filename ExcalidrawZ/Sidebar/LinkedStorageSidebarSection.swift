//
//  LinkedStorageSidebarSection.swift
//  ExcalidrawZ
//

import SwiftUI
import SwiftyAlert
import CoreData

struct LinkedStorageSidebarSection: View {
    @Environment(\.containerHorizontalSizeClass) private var containerHorizontalSizeClass
    @Environment(\.sidebarHoverSuppressed) private var hoverSuppressed
    @Environment(\.sidebarHoverAnimationsEnabled) private var hoverAnimationsEnabled
    @Environment(\.usesTouchSidebarLayout) private var usesTouchSidebarLayout
    @Environment(FileState.self) private var fileState
    @AppStorage("ShowLinkedStorageEmptyPlaceholder") private var showEmptyPlaceholder = true
    @AppStorage(LinkedStorageRootOrder.storageKey) private var savedRootOrder = ""
    @State private var isHovered = false

    private var showsHover: Bool { !hoverSuppressed && isHovered }

    var body: some View {
        LocalFoldersProvider { folders in
            let roots = LinkedStorageRoot.ordered(defaultRoots(in: folders), savedOrder: savedRootOrder)
            let rootItems = Set(roots.map(\.dragItem))
            VStack(alignment: .leading, spacing: 0) {
                header

                if roots.isEmpty, showEmptyPlaceholder {
                    emptyPlaceholder
                        .background {
                            ZStack {
                                RoundedRectangle(cornerRadius: 20)
                                    .fill(.regularMaterial)
                                RoundedRectangle(cornerRadius: 20)
                                    .stroke(.secondary, lineWidth: 0.5)
                            }
                        }
                        .padding(.vertical, 10)
                        .transition(.scale(scale: 0, anchor: .topTrailing).combined(with: .opacity))
                } else {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(roots) { root in
                            Section {
                                rootRow(root, folders: folders, rootItems: rootItems)
                            }
                        }
                    }
                    .animation(.smooth(duration: 0.2), value: savedRootOrder)
                    .modifier(LocalFolderSidebarExpansionModifier())
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .trackSidebarHover($isHovered)
            .animation(.smooth, value: showEmptyPlaceholder)
        }
    }

    private func defaultRoots(in folders: FetchedResults<LocalFolder>) -> [LinkedStorageRoot] {
        LinkedStorageRoot.defaults(localFolders: Array(folders))
    }

    @ViewBuilder
    private func rootRow(_ root: LinkedStorageRoot, folders: FetchedResults<LocalFolder>, rootItems: Set<ItemDragState.DragItem>) -> some View {
        let reorder = SidebarRowReorderAction(
            item: root.dragItem,
            contains: { rootItems.contains($0) },
            dropTypes: [.excalidrawLocalFolderRow, .excalidrawLinkedStorageRoot]
        ) { source, edge in
            let roots = defaultRoots(in: folders)
            guard let sourceRoot = roots.first(where: { $0.dragItem == source }) else { return }
            var order = LinkedStorageRootOrder(savedOrder: savedRootOrder, defaultIDs: roots.map(\.orderID))
            if order.move(sourceRoot.orderID, relativeTo: root.orderID, edge: edge) {
                savedRootOrder = order.savedOrder
            }
        }

        switch root {
            case .local(let folder):
                LocalFoldersView(folder: folder, sortField: fileState.sortField, reorder: reorder) {
                    fileState.selectNeighborAfterRemovingLocalFolder(folder, from: folders)
                }
        }
    }

    private var header: some View {
        HStack {
            Text(.localizable(.linkedStorageTitle))
                .foregroundStyle(.secondary)

            Spacer()

            LinkedStorageAddMenu { _ in
                SidebarSectionAddIcon(
                    accessibilityLabel: Text(.localizable(.linkedStorageAddStorage))
                )
            }
            .labelStyle(.iconOnly)
            .buttonStyle(.borderless)
            .opacity(usesTouchSidebarLayout || showsHover ? 1 : 0.4)
            .animation(
                hoverAnimationsEnabled && !hoverSuppressed ? .smooth : nil,
                value: showsHover
            )
#if os(macOS)
            .controlSize(.large)
            .padding(.trailing, 2)
#endif
        }
        .padding(.leading, usesTouchSidebarLayout ? 10 : 0)
        .frame(maxWidth: .infinity)
        .font(usesTouchSidebarLayout ? .subheadline.weight(.semibold) : .callout.bold())
    }

    private var emptyPlaceholder: some View {
        VStack(spacing: 12) {
            LinkedStorageLocalFolderIcon(size: 28)
                .frame(width: 32, height: 32)

            Text(.localizable(.linkedStorageEmptyDescription))
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal)

            VStack(spacing: 6) {
                LinkedStorageAddMenu { _ in
                    Label(
                        String(localizable: .linkedStorageLinkLocalFolder),
                        systemImage: "folder.badge.plus"
                    )
                }
                .font(.footnote)
                .modernButtonStyle(style: .glassProminent, shape: .modern)

                if containerHorizontalSizeClass == .compact {
                    Button {
                        showEmptyPlaceholder = false
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "xmark")
                            Text(localizable: .generalButtonClose)
                        }
                    }
                    .font(.footnote)
                    .modernButtonStyle(style: .glass, shape: .modern)
                }
            }
        }
        .padding(.vertical, 24)
        .frame(maxWidth: .infinity)
        .overlay(alignment: .topLeading) {
            if containerHorizontalSizeClass != .compact {
                Button {
                    showEmptyPlaceholder = false
                } label: {
                    Image(systemName: "xmark")
                        .foregroundStyle(.secondary)
                }
                .modernButtonStyle(style: .borderless)
                .padding()
            }
        }
    }
}
