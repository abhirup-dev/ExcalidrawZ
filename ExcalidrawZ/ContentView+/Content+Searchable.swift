//
//  Content+Searchable.swift
//  ExcalidrawZ
//
//  Created by Dove Zachary on 3/25/25.
//

import SwiftUI
import SwiftyAlert
import CoreData

import ChocofordUI
import SFSafeSymbols

struct ExcalidrawSearchEnvrionmentKey: EnvironmentKey {
    static let defaultValue: SearchExcalidrawAction = SearchExcalidrawAction(isSearchPresented: .constant(false))
}

extension EnvironmentValues {
    var searchExcalidrawAction: SearchExcalidrawAction {
        get { self[ExcalidrawSearchEnvrionmentKey.self] }
        set { self[ExcalidrawSearchEnvrionmentKey.self] = newValue }
    }
}

struct SearchExcalidrawAction {
    @Binding var isSearchPresented: Bool
    
    func callAsFunction() {
        isSearchPresented.toggle()
    }
}


struct SearchableModifier: ViewModifier {
    @Environment(FileState.self) private var fileState
    
    @State private var isSearchSheetPresented = false
    
    func body(content: Content) -> some View {
        content
            .background {
                Button("Find a board or file") { isSearchSheetPresented = true }
                    .keyboardShortcut("k").opacity(0).allowsHitTesting(false)
                Button {
                    isSearchSheetPresented.toggle()
                } label: { }
                    .opacity(0.01)
                    .keyboardShortcut("f", modifiers: [.command, .shift])
                Button {
                    isSearchSheetPresented.toggle()
                } label: { }
                    .opacity(0.01)
                    .keyboardShortcut("f", modifiers: fileState.currentActiveFile == nil ? [.command] : [.command, .shift])
                
                if #available(macOS 14.0, *) { } else {
                    Button {
                        isSearchSheetPresented = false
                    } label: { }
                        .opacity(0.01)
                        .keyboardShortcut(.escape)
                }
            }
            .sheet(isPresented: $isSearchSheetPresented) {
                SerachContent(source: .sheet) {
                    isSearchSheetPresented = false
                }
                .padding(10)
                .swiftyAlert()
#if os(macOS)
                .frame(width: 500, height: 400)
#endif
            }
            .environment(
                \.searchExcalidrawAction,
                 SearchExcalidrawAction(isSearchPresented: $isSearchSheetPresented)
            )
    }
}

struct SearchResultsProvider: View {
    @Environment(\.managedObjectContext) private var viewContext
    @Environment(\.alertToast) private var alertToast
    
    var searchText: String
    var content: ([FileState.ActiveFile]) -> AnyView
    
    init<Content: View>(
        searchText: String,
        @ViewBuilder content: @escaping ([FileState.ActiveFile]) -> Content
    ) {
        self.searchText = searchText
        self.content = { files in
            AnyView(content(files))
        }
    }
    
    @State private var searchResults: [FileState.ActiveFile] = []
        
    @State private var isSearching = false
    
    var body: some View {
        content(searchResults)
            .onReceive(NotificationCenter.default.publisher(for: .linkedFolderContentsDidChange)) { _ in fetchFiles() }
            .onChange(of: searchText, initial: true, throttle: 0.5, latest: true) { newValue in
                fetchFiles()
            }
    }
    
    private func fetchFiles() {
        let query = searchText
        Task {
            isSearching = true
            do {
                let searchLocalFiles = await LinkedFolderIndex.shared.drawingFiles(matching: query).map(\.url)
                guard query == searchText else { return }
                try await viewContext.perform {
                    let fileFetchRequest = NSFetchRequest<File>(entityName: "File")
                    if !searchText.isEmpty {
                        fileFetchRequest.predicate = NSPredicate(format: "name contains %@", searchText)
                    }
                    let searchFiles = try viewContext.fetch(fileFetchRequest)
                    
                    let collaborationFilesFetchRequest = NSFetchRequest<CollaborationFile>(entityName: "CollaborationFile")
                    if !searchText.isEmpty {
                        collaborationFilesFetchRequest.predicate = NSPredicate(format: "name contains %@", searchText)
                    }
                    let searchCollaborationFiles = try viewContext.fetch(collaborationFilesFetchRequest)
                    
                    let searchResults: [FileState.ActiveFile] = searchFiles.map {
                        .file($0)
                    } + searchLocalFiles.map {
                        .localFile($0)
                    } + searchCollaborationFiles.map {
                        .collaborationFile($0)
                    }
                    
                    withAnimation(.smooth) {
                        self.searchResults = searchResults
                    }
                }
            } catch {
                alertToast(error)
            }
            isSearching = false
        }
    }
}

struct SerachContent: View {
    @Environment(\.managedObjectContext) private var viewContext
    @Environment(\.alertToast) private var alertToast
    
    @Environment(FileState.self) private var fileState
    
    enum Source {
        case normal
        case sheet
    }
    
    var withDismissButton: Bool
    var source: Source
    var dismiss: () -> Void
    
    init(
        withDismissButton: Bool = true,
        source: Source,
        dismissAction: @escaping () -> Void
    ) {
        self.withDismissButton = withDismissButton
        self.source = source
        self.dismiss = dismissAction
    }
    
    @State private var searchText = ""
    
    @State private var searchFiles: [File] = []
    @State private var searchFilesPath: [String] = []
    @State private var searchLocalFiles: [URL] = []
    
    @State private var isSearching = false
    
    @State private var selectionIndex: Int?
#if os(macOS)
    @Environment(LiveBoards.self) private var workspace
    @State private var directory: [HomeEntry] = []
    @State private var monitor: Any?
    private var boards: [HomeEntry] {
        directory.filter { searchText.isEmpty || $0.id.absoluteString.localizedCaseInsensitiveContains(searchText) }
            .sorted { $0.activity > $1.activity }
    }
    private var boardCount: Int { boards.count }
#else
    private let boardCount = 0
#endif
    
    @FocusState private var isFocused: Bool
#if os(iOS)
    let tapSelectCount = 1
#elseif os(macOS)
    let tapSelectCount = 1
#endif
    
    var body: some View {
        VStack(spacing: 0) {
            TextField(
                "",
                text: $searchText,
                prompt: Text("Search boards and files")
            )
            .textFieldStyle(SearchTextFieldStyle())
            .focused($isFocused)
            .submitLabel(.go)
            .onSubmit {
                onSelect(selectionIndex ?? 0)
            }
            .overlay(alignment: .trailing) {
                if withDismissButton {
                    Button {
                        dismiss()
                    } label: {
                        Label(.localizable(.generalButtonCancel), systemSymbol: .xmarkCircleFill)
                            .labelStyle(.iconOnly)
                            .foregroundStyle(.secondary)
                            .padding()
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.borderless)
                    .keyboardShortcut(.escape)
                    .padding(.trailing, {
                        if #available(macOS 26.0, iOS 26.0, *) {
                            0
                        } else {
                            20
                        }
                    }())
                }
            }

            Divider()

            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 0, pinnedViews: .sectionHeaders) {
#if os(macOS)
                        if !boards.isEmpty {
                            searchResultSection("Boards") {
                                ForEach(Array(boards.enumerated()), id: \.element.id) { i, board in
                                    SearchItemRow(image: NSWorkspace.shared.icon(for: .excalidrawFile),
                                                  title: board.name, subtitle: board.source,
                                                  isSelected: selectionIndex == i)
                                        .id(board.id)
                                        .onTapGesture { workspace.show(board.id, in: fileState); dismiss() }
                                }
                            }
                        }
#endif
                        filesSection()
                        
                        localFilesSection()
                    }
                    .padding()
                }
                .watch(value: selectionIndex) { newValue in
                    if let newValue {
                        withAnimation {
                            #if os(macOS)
                            if newValue < boardCount { proxy.scrollTo(boards[newValue].id); return }
#endif
                            let newValue = newValue - boardCount
                            if newValue < searchFiles.count {
                                proxy.scrollTo(searchFiles[newValue])
                            } else if newValue < searchFiles.count + searchLocalFiles.count {
                                proxy.scrollTo(searchLocalFiles[newValue - searchFiles.count])
                            }
                        }
                    }
                }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .linkedFolderContentsDidChange)) { _ in fetchFiles() }
        .onChange(of: searchText, initial: true, throttle: 0.5, latest: true) { newValue in
            fetchFiles()
        }
#if canImport(AppKit)
        .task {
            if LiveBoards.enabled { await HomeEntry.load(workspace.remote) { items, _ in directory = items } }
        }
        .onChange(of: searchText) { _, _ in selectionIndex = nil }
        .onDisappear { if let monitor { NSEvent.removeMonitor(monitor); self.monitor = nil } }
        .onAppear {
            monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown]) { nsevent in
                let maxIndex = boardCount + searchFiles.count + searchLocalFiles.count - 1
                guard isFocused, maxIndex >= 0 else { return nsevent }
                if nsevent.keyCode == 125 { // arrow down
                    selectionIndex = min(maxIndex, (selectionIndex ?? -1) + 1)
                } else if nsevent.keyCode == 126 { // arrow up
                    if selectionIndex == 0 {
                        selectionIndex = nil
                    } else if let selectionIndex {
                        self.selectionIndex = max(selectionIndex - 1, 0)
                    }
                }
                return nsevent
            }
            isFocused = true
        }
#endif
        .onDisappear {
            selectionIndex = nil
            isSearching = false
        }
    }
    
    @ViewBuilder
    private func filesSection() -> some View {
        if !searchFiles.isEmpty {
            searchResultSection(.localizable(.searchResultsSectionFilesTitle)) {
                ForEach(Array(searchFiles.enumerated()), id: \.element) { i, file in
                    SwiftUI.Group {
#if canImport(AppKit)
                        SearchItemRow(
                            image: NSWorkspace.shared.icon(for: .excalidrawFile),
                            title: file.name ?? String(localizable: .generalUntitled),
                            subtitle: searchFilesPath[i],
                            isSelected: selectionIndex == boardCount + i
                        )
#elseif canImport(UIKit)
                        SearchItemRow(
                            image: UIImage.icon(for: .excalidrawFile),
                            title: file.name ?? String(localizable: .generalUntitled),
                            subtitle: searchFilesPath[i],
                            isSelected: selectionIndex == boardCount + i
                        )
#endif
                    }
                    .onTapGesture(count: tapSelectCount) {
                        fileState.setActiveFile(.file(file))
                        dismiss()
                    }
                }
            }
        }
    }
    
    @ViewBuilder
    private func localFilesSection() -> some View {
        if !searchLocalFiles.isEmpty {
            searchResultSection(.localizable(.searchResultsSectionLocalFilesTitle)) {
                ForEach(Array(searchLocalFiles.enumerated()), id: \.element) { i, file in
                    SwiftUI.Group {
#if canImport(AppKit)
                        SearchItemRow(
                            image: NSWorkspace.shared.icon(forFile: file.filePath),
                            title: file.deletingPathExtension().lastPathComponent,
                            subtitle: file.filePath,
                            isSelected: selectionIndex == boardCount + i + searchFiles.count
                        )
#elseif canImport(UIKit)
                        SearchItemRow(
                            image: UIImage.icon(forFileURL: file),
                            title: file.deletingPathExtension().lastPathComponent,
                            subtitle: file.filePath,
                            isSelected: selectionIndex == boardCount + i + searchFiles.count
                        )
#endif
                    }
                    .onTapGesture(count: tapSelectCount) {
                        fileState.setActiveFile(.localFile(file))
                        dismiss()
                    }
                }
            }
        }
    }
    
    
    @ViewBuilder
    private func searchResultSection<Content: View>(
        _ header: LocalizedStringKey,
        @ViewBuilder content: () -> Content
    ) -> some View {
        Section {
            content()
        } header: {
            HStack {
                Text(header)
                Spacer()
            }
            .font(.headline)
            .padding(4)
            .apply{ content in
                if #available(macOS 26.0, iOS 26.0, *), source == .normal {
                    content
                        .background(Color.textBackgroundColor)
                } else {
                    content
                        .background(.background)
#if canImport(AppKit)
                        .visualEffect(material: .sheet)
#endif
                }
            }
        }
    }
    
    private func getFileGroupPath(file: File) -> String {
        if file.inTrash {
            return "In Trash..."
        }
        var tree: [Group] = []
        var group: Group? = file.group
        if let group {
            tree.insert(group, at: 0)
        }
        var depth = 0
        while let parent = group?.parent, depth < 10 {
            tree.insert(parent, at: 0)
            group = parent
            depth += 1
        }
        return tree.map{ $0.name ?? String(localizable: .generalUntitled) }.joined(separator: " > ")
    }
    
    private func fetchFiles() {
        let query = searchText
        Task {
            isSearching = true
            do {
                let searchLocalFiles = await LinkedFolderIndex.shared.drawingFiles(matching: query).map(\.url)
                guard query == searchText else { return }
                try await viewContext.perform {
                    let fileFetchRequest = NSFetchRequest<File>(entityName: "File")
                    if !searchText.isEmpty {
                        fileFetchRequest.predicate = NSPredicate(format: "name contains %@", searchText)
                    }
                    let searchFiles = try viewContext.fetch(fileFetchRequest)
                    
                    self.searchFiles = searchFiles
                    self.searchLocalFiles = searchLocalFiles
                    
                    self.searchFilesPath = searchFiles.map {
                        getFileGroupPath(file: $0)
                    }
                }
            } catch {
                alertToast(error)
            }
            isSearching = false
        }
    }
    
    private func onSelect(_ position: Int) {
#if os(macOS)
        if boards.indices.contains(position) {
            workspace.show(boards[position].id, in: fileState)
            dismiss()
            return
        }
#endif
        let index = position - boardCount
        guard index >= 0 else { return }
        if index < searchFiles.count {
            let file = searchFiles[index]
            fileState.setActiveFile(.file(file))
            dismiss()
        } else if index < searchFiles.count + searchLocalFiles.count {
            Task {
                let file = searchLocalFiles[index - searchFiles.count]
                fileState.setActiveFile(.localFile(file))
                dismiss()
            }
        }
    }
}

fileprivate struct SearchTextFieldStyle: TextFieldStyle {
    @FocusState private var isFocused: Bool
    
    public func _body(configuration: TextField<Self._Label>) -> some View {
        HStack {
            Image(systemSymbol: .magnifyingglass)
            
            configuration
                .focused($isFocused)
                .textFieldStyle(.plain)
        }
        .padding(10)
    }
}

fileprivate struct SearchItemRow: View {
    
#if canImport(AppKit)
    typealias PlatformImage = NSImage
#elseif canImport(UIKit)
    typealias PlatformImage = UIImage
#endif
    
    var image: PlatformImage?
    var title: String
    var subtitle: String
    var isSelected: Bool
    
    init(
        image: PlatformImage?,
        title: String,
        subtitle: String,
        isSelected: Bool
    ) {
        self.image = image
        self.title = title
        self.subtitle = subtitle
        self.isSelected = isSelected
    }
    
    @State private var isHovered = false

    private var icon: Image {
        if let image {
            return Image(platformImage: image)
        } else if #available(macOS 15.0, iOS 18.0, *) {
            return Image(systemSymbol: .document)
        } else {
            return Image(systemSymbol: .doc)
        }
    }
    
    var body: some View {
        HStack(spacing: 10) {
            icon
                .resizable()
                .scaledToFit()
                .frame(width: 32, height: 40)
            VStack(alignment: .leading, spacing: 6) {
                Text(title).font(.headline)
                Text(subtitle).font(.footnote)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer()
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .contentShape(Rectangle())
        .background {
            if isHovered {
                RoundedRectangle(cornerRadius: 8)
                    .fill(.regularMaterial)
            }
            if isSelected {
                RoundedRectangle(cornerRadius: 8)
                    .stroke(Color.accentColor, lineWidth: 2)
            }
        }
        .onHover { isHovered in
            withAnimation {
                self.isHovered = isHovered
            }
        }
    }
}
