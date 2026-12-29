//
//  SettingsView.swift
//  ExcalidrawZ
//
//  Created by Dove Zachary on 2023/5/12.
//

import SwiftUI
import ChocofordUI
import SFSafeSymbols

struct SettingsView: View {
    @Environment(\.containerHorizontalSizeClass) private var containerHorizontalSizeClass
    @Environment(\.containerVerticalSizeClass) private var containerVerticalSizeClass
    @Environment(\.dismiss) private var dismiss

    /// App-level deep-link bus — see `SettingsRouter` for the rationale on
    /// why this isn't `LayoutState`.
    @Bindable private var router = SettingsRouter.shared

    @State private var selection: Route?

#if os(iOS)
    @State private var columnVisibility: NavigationSplitViewVisibility = .all

    init(usesRegularWidth: Bool) {
        let initialSelection = SettingsRouter.shared.pendingRoute ?? (usesRegularWidth ? .general : nil)
        _selection = State(initialValue: initialSelection)
    }
#endif

    var body: some View {
        content()
            .task {
                // Honor a pending deep-link first; fall back to default tab.
                if let route = router.pendingRoute {
                    selection = route
                    router.pendingRoute = nil
                    return
                }
#if os(macOS)
                if selection == nil, containerHorizontalSizeClass != .compact {
                    selection = .general
                }
#endif
            }
            // The Settings window is reused across openings on macOS, so a
            // second deep-link request after the window already exists won't
            // re-fire `.task` — observe the published value to handle that.
            .watch(value: router.pendingRoute) { newValue in
                guard let newValue else { return }
                selection = newValue
                router.pendingRoute = nil
            }
    }

    
    private func content() -> AnyView {
#if os(iOS)
        return AnyView(NavigationSplitView(columnVisibility: $columnVisibility) {
            sidebar
                .navigationTitle(.localizable(.settingsNavigationTitle))
        } detail: {
            detail(for: selection)
        }
        .navigationSplitViewStyle(.balanced))
#else
        if #available(macOS 14.0, iOS 17.0, *) {
            return AnyView(NavigationSplitView {
                sidebar
#if os(macOS)
                    .toolbar(removing: .sidebarToggle)
#endif
                    .navigationTitle(.localizable(.settingsNavigationTitle))
            } detail: {
                detail(for: selection)
            })
            
        } else {
            return AnyView(NavigationSplitView {
                sidebar
#if os(macOS)
                    .background(
                        List(selection: $selection) {}
                    )
#endif
                    .navigationTitle(.localizable(.settingsNavigationTitle))
            } detail: {
                detail(for: selection)
            }
#if os(macOS)
            .removeSettingsSidebarToggle()
#endif
            )
        }
#endif
    }
    
    @ViewBuilder
    private var sidebar: some View {
#if os(macOS)
        VStack(spacing: 0) {
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(Route.allCases) { route in
                        Button {
                            selection = route
                        } label: {
                            Label(route.text, systemSymbol: route.iconSymbol)
                                .labelStyle(.titleAndIcon)
                        }
                        .buttonStyle(
                            .excalidrawSidebarRow(
                                isSelected: selection == route,
                                isMultiSelected: false
                            )
                        )
                    }
                }
                .padding(10)
            }
        }
#elseif os(iOS)
        List(selection: $selection) {
            Section {
                ForEach(Route.allCases) { route in
                    NavigationLink(value: route) {
                        Label(route.text, systemSymbol: route.iconSymbol)
                    }
                }
            }
//            ForEach(Route.allCases) { route in
//                Button {
//                    selection = route
//                } label: {
//                    Text(route.text)
//                }
//                .buttonStyle(
//                    ListButtonStyle(
//                        showIndicator: true,
//                        selected: selection == route
//                    )
//                )
//            }
        }
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                if containerVerticalSizeClass == .compact {
                    Button(role: .cancel) {
                        dismiss()
                    } label: {
                        Label(.localizable(.generalButtonClose), systemSymbol: .xmark)
                    }
                }
            }
        }
#endif
    }
    
    @ViewBuilder
    private func detail(for selection: Route?) -> some View {
        if let route = selection {
            detailView(for: route)
        } else {
            ZStack {
                Color.clear
                Text("No selection")
            }
        }
    }
    
    @ViewBuilder
    func detailView(for route: Route) -> some View {
        switch route {
            case .general:
                GeneralSettingsView()
            case .excalidraw:
                ExcalidrawSettingsView()
//            case .fileHistory:
//                FileHistorySettingsView()

            case .medias:
                MediasSettingsView()

            case .backups:
                BackupsSettingsView()
            case .security:
                SecuritySettingsView()
#if os(macOS)
            case .fonts:
                FontsSettingsView()
#elseif os(iOS)
            case .pencil:
                PencilSettingsView()
#endif

            case .about:
                AboutView()
        }
    }
}

extension SettingsView {
    enum Route: CaseIterable, Identifiable, Hashable {
        case general
        case excalidraw
//        case fileHistory
        case medias
        case backups
        case security
#if os(macOS)
        case fonts
#elseif os(iOS)
        case pencil
#endif

        case about

        var text: LocalizedStringKey {
            switch self {
                case .general:
                    return .localizable(.settingsGeneralName)
                case .excalidraw:
                    return "Excalidraw"
//                case .fileHistory:
//                    return "File history"
                case .medias:
                    return .localizable(.settingsMediasName)

                case .backups:
                    return .localizable(.settingsBackupsName)
                case .security:
                    return .localizable(.settingsSecurityName)
#if os(macOS)
                case .fonts:
                    return .localizable(.settingsFontsName)
#elseif os(iOS)
                case .pencil:
                    return "Apple Pencil"
#endif
                case .about:
                    return .localizable(.settingsAboutName)
            }
        }

        var iconSymbol: SFSymbol {
            switch self {
                case .general:
                    return .gearshape
                case .excalidraw:
                    return .pencilAndOutline
//                case .fileHistory:
//                    return .clockArrowCirclepath
                case .medias:
                    return .photoOnRectangle
                case .backups:
                    return .clockArrowCirclepath
                case .security:
                    return .lockShield
#if os(macOS)
                case .fonts:
                    return .textformat
#elseif os(iOS)
                case .pencil:
                    return .pencilTip
#endif
                case .about:
                    return .infoCircle
            }
        }

        var id: String {
            switch self {
                case .general: "general"
                case .excalidraw: "excalidraw"
//                case .fileHistory:
//                    "fileHistory"
                case .medias: "medias"
                case .backups: "backups"
                case .security: "security"
#if os(macOS)
                case .fonts: "fonts"
#elseif os(iOS)
                case .pencil: "pencil"
#endif
                case .about: "about"
            }
        }
    }
}

#if DEBUG
//struct SettingsView_Previews: PreviewProvider {
//    static var previews: some View {
//        SettingsView()
//            .environment(AppSettingsStore())
//            .environment(UpdateChecker())
//    }
//}
#endif
