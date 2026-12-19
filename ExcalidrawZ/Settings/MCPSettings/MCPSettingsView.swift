//
//  MCPSettingsView.swift
//  ExcalidrawZ
//
//  Settings for the local MCP server that external agents connect to.
//

import SwiftUI
import ChocofordUI

struct MCPSettingsView: View {
    @Environment(\.containerHorizontalSizeClass) var containerHorizontalSizeClass
    @Environment(Store.self) var store
    @Bindable var mcpServerController = ExcalidrawZMCPServerController.shared
    var onUpgrade: (@MainActor (Store.ReachPaywallReason) -> Void)?

    @State var isPresentingMCPConnectionGuide: Bool = false
    @State var isPresentingMCPBasicReadMeEditor: Bool = false
    @State var selectedMCPConnectionGuideTab: MCPConnectionGuideTab = .claude

    var usesCompactSettingsLayout: Bool {
#if os(iOS)
        containerHorizontalSizeClass == .compact
#else
        false
#endif
    }

    var canRunMCPServer: Bool {
        ExcalidrawZMCPServerController.isAvailable
    }

    var body: some View {
        SwiftUI.Group {
            if #available(macOS 14.0, iOS 17.0, *) {
                Form {
                    mcpSettingsSection
                }
                .formStyle(.grouped)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        mcpSettingsSection
                    }
                    .padding()
                }
            }
        }
        .sheet(isPresented: $isPresentingMCPConnectionGuide) {
            mcpConnectionGuideSheet
        }
        .sheet(isPresented: $isPresentingMCPBasicReadMeEditor) {
            mcpBasicReadMeEditorSheet
        }
    }
}
