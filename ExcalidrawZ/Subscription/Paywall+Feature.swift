//
//  Paywall+Feature.swift
//  ExcalidrawZ
//
//  Created by Codex on 5/13/26.
//

import SwiftUI
import ChocofordUI
import SFSafeSymbols

extension Paywall {
    struct Feature: Identifiable, Hashable {
        let id: String
        let symbol: SFSymbol
        let title: String
        let subtitle: String
        let badge: String?

        var mcpServiceMode: ExcalidrawMCPServiceMode? {
            switch id {
                case Self.basicMCPServices.id:
                    .basic
                default:
                    nil
            }
        }

        private init(
            id: String,
            symbol: SFSymbol,
            title: String,
            subtitle: String,
            badge: String? = nil
        ) {
            self.id = id
            self.symbol = symbol
            self.title = title
            self.subtitle = subtitle
            self.badge = badge
        }

        static let completeCanvasWorkspace = Feature(
            id: "complete-canvas-workspace",
            symbol: .pencilTipCropCircle,
            title: String(localizable: .paywallFeatureDrawTitle),
            subtitle: String(localizable: .paywallFeatureDrawMessage)
        )

        static let basicMCPServices = Feature(
            id: "basic-mcp-services",
            symbol: .serverRack,
            title: String(localizable: .paywallFeatureMCPTitle),
            subtitle: String(localizable: .paywallFeatureMCPMessage)
        )

        static let unlimitedCollaborationTools = Feature(
            id: "unlimited-collaboration-tools",
            symbol: .person2Wave2,
            title: String(localizable: .paywallFeatureStarterCollaborationTitle),
            subtitle: String(localizable: .paywallFeatureStarterCollaborationMessage)
        )

        static let presentation = Feature(
            id: "presentation",
            symbol: .rectangleStack,
            title: String(localizable: .paywallFeaturePresentationTitle),
            subtitle: String(localizable: .paywallFeaturePresentationMessage)
        )
    }
}
