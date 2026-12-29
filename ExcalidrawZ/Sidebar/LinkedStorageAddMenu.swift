//
//  LinkedStorageAddMenu.swift
//  ExcalidrawZ
//

import SwiftUI
#if os(macOS)
import AppKit
#endif

/// Entry point for linking local folders in the sidebar and compact browse views.
struct LinkedStorageAddMenu<AdditionalContent: View, Label: View>: View {
    @State private var isImportLocalFolderDialogPresented = false

    private let additionalContent: () -> AdditionalContent
    private let label: (Bool) -> Label
    private let hasAdditionalContent: Bool

    init(
        @ViewBuilder additionalContent: @escaping () -> AdditionalContent,
        @ViewBuilder label: @escaping (Bool) -> Label
    ) {
        self.additionalContent = additionalContent
        self.label = label
        self.hasAdditionalContent = AdditionalContent.self != EmptyView.self
    }

    var body: some View {
        SwiftUI.Group {
            if hasAdditionalContent {
                Menu {
                    additionalContent()

                    Button {
                        isImportLocalFolderDialogPresented = true
                    } label: {
                        SwiftUI.Label {
                            Text(.localizable(.linkedStorageLinkLocalFolder))
                        } icon: {
                            LinkedStorageLocalFolderIcon(size: 16)
                        }
                    }
                    .labelStyle(.titleAndIcon)
                } label: {
                    label(false)
                }
                .menuIndicator(.hidden)
            } else {
                Button {
                    isImportLocalFolderDialogPresented = true
                } label: {
                    label(false)
                }
            }
        }
        .modifier(
            ImportLocalFolderModifier(
                isPresented: $isImportLocalFolderDialogPresented
            )
        )
    }
}

struct LinkedStorageLocalFolderIcon: View {
    let size: CGFloat

    @ViewBuilder
    var body: some View {
#if os(macOS)
        if let finderURL = NSWorkspace.shared.urlForApplication(
            withBundleIdentifier: "com.apple.finder"
        ) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: finderURL.path))
                .resizable()
                .scaledToFit()
                .frame(width: size, height: size)
        } else {
            fallbackIcon
        }
#else
        fallbackIcon
#endif
    }

    private var fallbackIcon: some View {
        Image(systemName: "folder.fill")
            .resizable()
            .scaledToFit()
            .frame(width: size, height: size)
            .foregroundStyle(.secondary)
    }
}

extension LinkedStorageAddMenu where AdditionalContent == EmptyView {
    init(@ViewBuilder label: @escaping (Bool) -> Label) {
        self.init(additionalContent: { EmptyView() }, label: label)
    }
}
