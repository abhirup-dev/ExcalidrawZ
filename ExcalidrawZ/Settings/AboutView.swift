//
//  AboutView.swift
//  ExcalidrawZ
//
//  Created by Dove Zachary on 2024/9/7.
//

import SwiftUI

import ChocofordUI

struct AboutView: View {
    private var appName: String {
        Bundle.main.infoDictionary?["CFBundleDisplayName"] as? String
        ?? Bundle.main.infoDictionary?["CFBundleName"] as? String
        ?? "Agent Boards"
    }

    private var appVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? ""
    }

    private var appBuild: String {
        Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? ""
    }

    var body: some View {
        if #available(macOS 13.0, *) {
            Form {
                content()
            }
            .formStyle(.grouped)
        } else {
            ScrollView {
                VStack(spacing: 14) {
                    VStack(spacing: 6) {
                        content()
                    }
                    .padding()
                    .background {
                        RoundedRectangle(cornerRadius: 8)
                            .fill(.regularMaterial)
                        RoundedRectangle(cornerRadius: 8)
                            .stroke(.gray.opacity(0.7))
                    }
                }
                .padding()
            }
        }
    }
    
    @ViewBuilder
    private func content() -> some View {
        Section {
            HStack {
                Text(.localizable(.settingsAboutVersion))
                Spacer()
                Text(appVersion)
                    .foregroundColor(.secondary)
            }
            HStack {
                Text(.localizable(.settingsAboutBuild))
                Spacer()
                Text(appBuild)
                    .foregroundColor(.secondary)
            }
        } header: {
            HStack {
                Spacer(minLength: 0)
                VStack(spacing: 4) {
                    Image("AppIcon-macOS")
                        .resizable()
                        .frame(width: 128, height: 128)
                    Text(appName)
                        .font(.title3)
                        .fontWeight(.bold)
                    Text("Native macOS viewer and editor for local .excalidraw files and Agent Boards.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .textCase(nil)
                        .padding(.top, 2)
                }
                Spacer(minLength: 0)
            }
            .padding(.bottom)
        } footer: {
            Text("Independent fork of ExcalidrawZ, licensed under the MIT License.")
                .foregroundStyle(.secondary)
        }
    }
}

#Preview {
    AboutView()
}
