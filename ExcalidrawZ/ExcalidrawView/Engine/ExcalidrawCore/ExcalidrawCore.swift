//
//  WebViewCoordinator.swift
//  ExcalidrawZ
//
//  Created by Dove Zachary on 2023/7/10.
//

import Observation
import SwiftUI
import WebKit
import Logging
import Combine
#if DEBUG && os(macOS)
import Darwin
#endif

@Observable
class ExcalidrawCore: NSObject {
#if canImport(AppKit)
    typealias PlatformImage = NSImage
#elseif canImport(UIKit)
    typealias PlatformImage = UIImage
#endif
    
    let logger = Logger(label: "ExcalidrawCore")
    
    var parent: ExcalidrawCanvasView?
    @ObservationIgnored lazy var errorStream: AsyncStream<Error> = {
        AsyncStream { continuation in
            publishError = {
                continuation.yield($0)
            }
        }
    }()
    internal var publishError: (_ error: Error) -> Void
    @ObservationIgnored private var configuredWebView: ExcalidrawWebView?

    var webView: ExcalidrawWebView {
        if let configuredWebView { return configuredWebView }
        configWebView()
        return configuredWebView!
    }
    @ObservationIgnored lazy var webActor = ExcalidrawWebActor(coordinator: self)
    @ObservationIgnored lazy var nativeEyeDropper = ExcalidrawNativeEyeDropperCoordinator(core: self)
    @ObservationIgnored @MainActor lazy var nativePaste = ExcalidrawNativePasteCoordinator(core: self)
    
    override init() {
        self.publishError = { error in }
        super.init()
        self.documentSyncController.attach(core: self)
    }
    
    var isNavigating = true
    var isDocumentLoaded = false
    var isCollabEnabled = false
    @ObservationIgnored private var isCollaborationCanvas = false
    private var isLoadingStateConfigured = false
    var isLoading: Bool {
        isLoadingStateConfigured && (isNavigating || !isDocumentLoaded || (isCollaborationCanvas && !isCollabEnabled))
    }
    private(set) var cameraState = CameraState()
    private(set) var selectedElementIDs: [String] = []
    private(set) var contentChangeToken = 0

    @ObservationIgnored var downloadCache: [String : Data] = [:]
    var downloads: [URLRequest : URL] = [:]
    
    
    var canUndo = false
    var canRedo = false
    private(set) var aiCameraSession = AICameraSessionInfo()
    private(set) var mathImageEditRequest: MathImageEditRequest?
    var nativeFileDrop: NativeFileDropSession?
    
    let documentSyncController = ExcalidrawDocumentSyncController()
    let currentFileSaveStreamBridge = ExcalidrawCore.CurrentFileSaveStreamBridge()
    private var lastVersion: Int = 0

    var hasInjectIndexedDBData = false

    @MainActor
    func noteAcceptedContentChange() {
        contentChangeToken &+= 1
    }

    // Track loaded MediaItem IDs for re-injection detection
    private var loadedMediaItemIDs: Set<String> = []

    internal var lastTool: ExcalidrawTool?
    weak var aiCameraEventSink: (any AICameraSessionEventSink)?

#if os(iOS)
    var lastPencilToolToggleAt: Date = .distantPast
    var isHandlingPencilToolToggle = false
#endif
    
    @MainActor
    func setup(parent: ExcalidrawCanvasView) {
        self.parent = parent
        isCollaborationCanvas = parent.type == .collaboration
        isLoadingStateConfigured = true
    }
    
    func configWebView() {
        logger.info("Configure Web View...")
        let config = WKWebViewConfiguration()
#if DEBUG && os(macOS)
        // The agent board client journals unconfirmed edits across app restarts.
        config.websiteDataStore = .default()
#else
        config.websiteDataStore = .nonPersistent()
#endif
        
        let userContentController = WKUserContentController()
        userContentController.add(self, name: "excalidrawZ")
        userContentController.addUserScript(WKUserScript(
            source: "window.__excalidrawZNativeSceneStorage = true;",
            injectionTime: .atDocumentStart,
            forMainFrameOnly: true
        ))
#if DEBUG && os(macOS)
        addAgentBoardScript(to: userContentController)
#endif
        
        do {
            let consoleHandlerScript = try WKUserScript(
                source: String(
                    contentsOf: Bundle.main.url(forResource: "overwrite_console", withExtension: "js")!,
                    encoding: .utf8
                ),
                injectionTime: .atDocumentStart,
                forMainFrameOnly: false
            )
            userContentController.addUserScript(consoleHandlerScript)
            userContentController.add(self, name: "consoleHandler") // it is necessary
            logger.info("Enable console handler.")
        } catch {
            logger.error("Config consoleHandler failed: \(error)")
        }
        
        config.userContentController = userContentController
        
        self.configuredWebView = ExcalidrawWebView(
            frame: .zero,
            configuration: config
        ) { key in
            switch key {
                case .number(let int):
                    Task { @MainActor in
                        let toolOrder = self.parent?.appPreference.toolbarToolOrder
                            ?? ExcalidrawToolbarToolOrder()
                        if let tool = toolOrder.tool(forShortcutNumber: int) {
                            guard let toolState = self.parent?.toolState,
                                  toolState.excalidrawWebCoordinator === self else {
                                return
                            }
                            try? await toolState.toggleTool(tool)
                        } else if self.parent == nil {
                            try? await self.toggleToolbarAction(key: int)
                        }
                    }
                case .char(let character):
                    Task { @MainActor in
                        guard self.parent?.toolState.excalidrawWebCoordinator === self else { return }
                        try? await self.toggleToolbarAction(key: character)
                    }
                case .space:
                    Task { @MainActor in
                        guard self.parent?.toolState.excalidrawWebCoordinator === self else { return }
                        try? await self.toggleToolbarAction(key: " ")
                    }
                case .escape:
                    Task { @MainActor in
                        guard self.parent?.toolState.excalidrawWebCoordinator === self else { return }
                        try? await self.toggleToolbarAction(key: "\u{1B}")
                    }
            }
        }
#if DEBUG
        if #available(macOS 13.3, iOS 16.4, *) {
            self.webView.isInspectable = true
        } else {
        }
#endif
        self.webView.navigationDelegate = self
        self.webView.uiDelegate = self
        
#if os(iOS)
        let pencilInteraction = UIPencilInteraction()
        pencilInteraction.delegate = self
        self.webView.addInteraction(pencilInteraction)
#endif
        
        DispatchQueue.main.async {
            self.refresh()
        }
    }
    
    public func refresh() {
        self.logger.info("refreshing...")
        let request: URLRequest
        switch self.parent?.type {
            case .normal:
#if DEBUG
                request = URLRequest(url: URL(string: "http://127.0.0.1:8486/index.html")!)
#else
                request = URLRequest(url: URL(string: "http://127.0.0.1:8487/index.html")!)
#endif
                self.webView.load(request)
            case .collaboration:
                var url = Secrets.shared.collabURL
                if let roomID = self.parent?.file?.roomID,
                   !roomID.isEmpty {
                    var components = URLComponents(url: url, resolvingAgainstBaseURL: false)
                    components?.fragment = "room=\(roomID)"
                    if let newURL = components?.url {
                        url = newURL
                    }
                    self.isCollabEnabled = true
                }
                request = URLRequest(url: url)
                self.logger.info("navigate to \(url), roomID: \(String(describing: self.parent?.file?.roomID))")
                self.webView.load(request)
            case nil:
                break
        }
    }
}

#if DEBUG && os(macOS)
extension ExcalidrawCore {
    private static let herdrBoardsDirectory: String? = {
        // In a sandbox NSHomeDirectory points to the app's container.
        guard let home = getpwuid(getuid())?.pointee.pw_dir else { return nil }
        return URL(fileURLWithPath: String(cString: home), isDirectory: true)
            .appendingPathComponent(".local/share/herdr-draw/links", isDirectory: true)
            .resolvingSymlinksInPath().path
    }()

    // The CLI creates an empty, private launch document per endpoint and board.
    // Never suppress saving for a normal drawing or an arbitrary nested path.
    static func agentBoard(for url: URL) -> (name: String, port: UInt16)? {
        guard url.isFileURL, let directory = herdrBoardsDirectory else { return nil }
        let resolved = url.standardizedFileURL.resolvingSymlinksInPath()
        let parent = resolved.deletingLastPathComponent()
        let name = resolved.deletingPathExtension().lastPathComponent
        guard resolved.pathExtension == "excalidraw",
              parent.deletingLastPathComponent().path == directory,
              let port = UInt16(parent.lastPathComponent), port > 0,
              String(port) == parent.lastPathComponent,
              name.range(of: "^[A-Za-z0-9][A-Za-z0-9._-]{0,63}$", options: .regularExpression) != nil
        else { return nil }
        return (name, port)
    }

    private func addAgentBoardScript(to controller: WKUserContentController) {
        guard let url = Bundle.main.url(forResource: "agent-sync", withExtension: "js",
                                        subdirectory: "excalidraw-latest"),
              let comments = Bundle.main.url(forResource: "agent-comments", withExtension: "js",
                                             subdirectory: "excalidraw-latest"),
              let commentSource = try? String(contentsOf: comments, encoding: .utf8),
              let source = try? String(contentsOf: url, encoding: .utf8) else {
            logger.warning("Agent board script is missing from the app bundle")
            return
        }
        controller.addUserScript(WKUserScript(source: """
            if (location.origin === "http://127.0.0.1:\(ExcalidrawServer.port)" &&
                location.pathname === "/index.html") {
                \(commentSource)
                window.__attachAgentBoard = (board, port) => {
                    window.agentBoardConfig = { url: "ws://127.0.0.1:" + port + "/", board, allowedBoards: [board] };
                    \(source)
                };
            }
            """, injectionTime: .atDocumentEnd, forMainFrameOnly: true))
    }

    @MainActor
    func startAgentBoardSync(fileID: String) async {
        guard parent?.type == .normal, parent?.fileState.currentActiveFile?.id == fileID,
              documentSyncController.currentLoadedFileID == fileID,
              let url = URL(string: fileID), let board = Self.agentBoard(for: url) else { return }
        do {
            _ = try await webView.callAsyncJavaScript(
                "window.__attachAgentBoard(board, port)", arguments: ["board": board.name, "port": Int(board.port)], contentWorld: .page
            )
        } catch {
            logger.warning("Failed to attach Agent board: \(error)")
        }
    }

    @MainActor
    func toggleAgentComments() async {
        guard parent?.type == .normal, let fileID = parent?.fileState.currentActiveFile?.id,
              documentSyncController.currentLoadedFileID == fileID else { return }
        do {
            _ = try await webView.callAsyncJavaScript(
                "window.toggleAgentComments(fileID)", arguments: ["fileID": fileID], contentWorld: .page
            )
        } catch {
            logger.warning("Cannot open comments: \(error)")
        }
    }

    @MainActor
    func stopAgentBoardSync(fileID: String?) async {
        _ = try? await webView.callAsyncJavaScript(
            "window.agentComments?.stop()", arguments: [:], contentWorld: .page
        )
        guard parent?.type == .normal, let fileID, let url = URL(string: fileID),
              Self.agentBoard(for: url) != nil else { return }
        _ = try? await webView.callAsyncJavaScript(
            "window.agentBoardSync?.stop()", arguments: [:], contentWorld: .page
        )
    }
}
#endif

extension ExcalidrawCore {
    func updateCameraState(_ camera: CameraState) {
        cameraState = camera
    }

    func updateSelectedElementIDs(_ ids: [String]) {
        selectedElementIDs = ids
    }

    func clearSelectedElementIDs() {
        selectedElementIDs = []
    }

    func updateAICameraSession(_ session: AICameraSessionInfo) {
        aiCameraSession = session
    }

    func updateLoadedMediaItemIDs(_ ids: Set<String>) {
        loadedMediaItemIDs = ids
    }

    func loadedMediaItemIDSnapshot() -> Set<String> {
        loadedMediaItemIDs
    }

    func requestMathImageEdit(_ request: MathImageEditRequest) {
        mathImageEditRequest = request
    }

    func clearMathImageEditRequest() {
        mathImageEditRequest = nil
    }

    /// Loads a file into the web view and returns once Excalidraw has actually applied
    /// the new scene (the JS helper is async). Callers can chain follow-up work like
    /// re-syncing canvas preferences without resorting to a delay.
    /// The optional `LoadFileResult` exposes JS-side telemetry (element count, duration)
    /// — currently unused, but typed so we don't have to touch this signature again.
    @discardableResult
    func loadFile(from file: ExcalidrawFile?, force: Bool = false) async -> LoadFileResult? {
        guard let file = file,
              let data = file.content else {
            logFileLoad(logger, "File load skipped: missing file or content", level: .warning)
            return nil
        }
        let outcome = await documentSyncController.load(
            fileID: file.id,
            data: data,
            force: force,
            validateCurrentParentFile: false
        )
        if case .loaded(let result) = outcome {
            return result
        }
        return nil
    }

    func waitUntilReadyForFileLoad(
        fileID: String,
        timeout: TimeInterval = 5
    ) async -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        var didLogWait = false

        while true {
            // Collaboration keeps `isLoading` true until the room opens. A new room,
            // however, must load its initial document before `openCollabMode()` runs.
            // Document readiness therefore depends only on WebView navigation and the
            // JS onload signal, not on the broader loading state used by the UI.
            let documentLoading = self.isNavigating || !self.isDocumentLoaded
            let webLoading = await self.webView.isLoading
            // The document load pipeline awaits media hydration after this gate;
            // it must not depend on the startup injection having run on time.
            if !documentLoading && !webLoading {
                return true
            }

            if Task.isCancelled {
                return false
            }

            if Date() >= deadline {
                logger.warning(
                    "Timed out waiting to load file \(fileID). documentLoading=\(documentLoading) webLoading=\(webLoading)"
                )
                return false
            }

            if !didLogWait {
                logger.info(
                    "Waiting for Excalidraw readiness before loading file \(fileID)"
                )
                didLogWait = true
            }
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
    }
}
