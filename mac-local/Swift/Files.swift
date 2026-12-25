import SwiftUI
import AppKit
import PDFKit
import UniformTypeIdentifiers

@MainActor final class FileTools: ObservableObject {
    @Published var roots: [URL] = []
    @Published var results: [URL] = []
    @Published var preview = ""
    @Published var status = ""
    private let fm = FileManager.default
    private var undoAction: (() throws -> Void)?
    private func failure(_ message: String) -> NSError {
        NSError(domain: "Files", code: 1, userInfo: [NSLocalizedDescriptionKey: message])
    }
    func chooseFolder() {
        let p = NSOpenPanel()
        p.canChooseDirectories = true
        p.canChooseFiles = false
        if p.runModal() == .OK, let url = p.url {
            let root = url.resolvingSymlinksInPath().standardizedFileURL
            if !roots.contains(root) { roots.append(root) }
        }
    }
    func revoke(_ root: URL) {
        roots.removeAll { $0 == root }
        results.removeAll()
        preview = ""
        undoAction = nil
    }
    /// Auto mode widens access from chosen folders to the whole home folder (never "/").
    var scope: [URL] { autoMode ? [URL(fileURLWithPath: NSHomeDirectory())] + roots : roots }
    private func checked(_ input: URL) throws -> URL {
        let u = input.standardizedFileURL
        guard u.isFileURL, let root = scope.first(where: { u.path == $0.path || u.path.hasPrefix($0.path + "/") }),
              u.resolvingSymlinksInPath().standardizedFileURL.path == u.path else {
            throw failure("Path is outside an authorized folder or contains a symbolic link.")
        }
        // A file that does not exist yet is never resolved above, so check its nearest existing parent for links too.
        var parent = u
        while parent.path != "/", !fm.fileExists(atPath: parent.path) { parent.deleteLastPathComponent() }
        guard parent.resolvingSymlinksInPath().standardizedFileURL.path.caseInsensitiveCompare(parent.path) == .orderedSame else {
            throw failure("Path is outside an authorized folder or contains a symbolic link.")
        }
        guard root.path != "/" else { throw failure("Select a folder below the filesystem root.") }
        // The disk ignores letter case, so this check must too.
        // Auto mode reaches the home folder, but never credential or app-data locations (.ssh, .aws, .config, Library, ...) unless you chose that folder yourself.
        if !roots.contains(where: { u.path == $0.path || u.path.hasPrefix($0.path + "/") }) {
            let rel = u.path.dropFirst(root.path.count).split(separator: "/")
            if rel.contains(where: { $0.hasPrefix(".") || $0.lowercased() == "library" }) {
                throw failure("That location can hold passwords or app data, so I don’t open it on my own. Choose the folder yourself under Files if you want it.")
            }
        }
        return u
    }
    private func path(_ s: String) throws -> URL {
        let expanded = (s as NSString).expandingTildeInPath
        if expanded.hasPrefix("/") { return try checked(URL(fileURLWithPath: expanded)) }
        guard let root = roots.first ?? scope.first, roots.count <= 1 else { throw failure("Use an absolute path or select one folder.") }
        return try checked(root.appendingPathComponent(expanded))
    }
    /// Auto mode searches the whole home folder through Spotlight: it never opens protected folders
    /// (Desktop, Documents…) one by one, so no macOS prompt can freeze the app mid-walk.
    private func spotlight(_ query: String) {
        let p = Process(), out = Pipe()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/mdfind")
        p.arguments = ["-onlyin", NSHomeDirectory(), "-name", query]
        p.standardOutput = out; p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { status = "Spotlight search unavailable."; return }
        DispatchQueue.global().asyncAfter(deadline: .now() + 4) { if p.isRunning { p.terminate() } }
        let text = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        let home = NSHomeDirectory() + "/Library/"
        let urls = text.split(separator: "\n").map { URL(fileURLWithPath: String($0)) }.filter { u in !u.path.hasPrefix(home) && !u.path.contains("/.") && !["/node_modules/", "/Pods/", "/DerivedData/", "/site-packages/", "/.venv/", "/build/"].contains { u.path.contains($0) } }
        // Closest name first (shortest file name that still contains the query), then shortest path.
        let ranked = urls.sorted { ($0.lastPathComponent.count, $0.path.count) < ($1.lastPathComponent.count, $1.path.count) }
        results = Array(ranked.prefix(40))
        status = "\(results.count) results" + (urls.count > 40 ? " (top 40 of \(urls.count); be more specific)" : "")
    }
    func search(_ query: String) throws {
        if autoMode && !query.isEmpty && roots.isEmpty { return spotlight(query) }
        guard !scope.isEmpty else { throw failure("Select a folder first.") }
        var found: [URL] = []
        let deadline = Date().addingTimeInterval(autoMode ? 4 : 1)
        var truncated = false
        for root in scope {
            guard root.path != "/" else { throw failure("Select a folder below the filesystem root.") }
            guard let e = fm.enumerator(at: root, includingPropertiesForKeys: [.isSymbolicLinkKey, .isRegularFileKey], options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { continue }
            for case let u as URL in e {
                if Date() > deadline { truncated = true; break }
                if autoMode && u.path == NSHomeDirectory() + "/Library" { e.skipDescendants(); continue }
                if (try? u.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == true {
                    e.skipDescendants()
                    continue
                }
                guard (try? checked(u)) != nil else { continue }
                if query.isEmpty || u.lastPathComponent.localizedCaseInsensitiveContains(query) { found.append(u) }
                if found.count >= 1000 { break }
            }
            if found.count >= 1000 { break }
        }
        results = found.sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
        status = "\(results.count) results" + ((truncated || results.count == 1000) ? " (partial, select a smaller folder)" : "")
    }
    func read(_ url: URL) throws -> String {
        let u = try checked(url)
        let values = try u.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
        guard values.isRegularFile == true, (values.fileSize ?? 0) <= 10_000_000 else { throw failure("Preview requires a file under 10 MB.") }
        let content: String
        if u.pathExtension.lowercased() == "pdf" {
            guard let pdf = PDFDocument(url: u) else { throw failure("Cannot read PDF.") }
            content = (0..<min(pdf.pageCount, 10)).compactMap { pdf.page(at: $0)?.string }.joined(separator: "\n")
        } else {
            content = try String(contentsOf: u, encoding: .utf8)
        }
        preview = String(content.prefix(40_000))
        return preview
    }
    func reveal(_ url: URL) throws {
        NSWorkspace.shared.activateFileViewerSelecting([try checked(url)])
    }
    private func confirm(_ message: String) -> Bool {
        if autoMode { return true }
        let a = NSAlert()
        a.messageText = "Confirm file action"
        a.informativeText = message
        a.addButton(withTitle: "Continue")
        a.addButton(withTitle: "Cancel")
        Attention.ping()
        defer { Attention.clear() }
        let yes = a.runModal() == .alertFirstButtonReturn
        if !yes { status = "Cancelled." }
        return yes
    }
    func action(_ kind: String, _ source: URL, _ destination: URL? = nil) throws {
        let s = try checked(source)
        guard !roots.contains(where: { $0.path == s.path || $0.path.hasPrefix(s.path + "/") }) else { throw failure("Cannot modify an authorized root.") }
        if kind == "trash" {
            guard confirm("Move \(s.path) to Trash?") else { return }
            _ = try checked(s)
            var trashed: NSURL?
            try fm.trashItem(at: s, resultingItemURL: &trashed)
            undoAction = nil
            if let t = trashed as URL? {
                undoAction = { [self] in
                    _ = try checked(s)
                    guard !fm.fileExists(atPath: s.path) else { throw failure("Original path is occupied.") }
                    try fm.moveItem(at: t, to: s)
                }
            }
        } else {
            guard let destination else { throw failure("Destination required.") }
            let d = try checked(destination)
            guard !fm.fileExists(atPath: d.path), d != s, !d.path.hasPrefix(s.path + "/") else { throw failure("Destination exists or is inside source.") }
            guard confirm("\(kind.capitalized) \(s.path) to \(d.path)?") else { return }
            _ = try checked(s)
            _ = try checked(d)
            if kind == "copy" {
                // Refuse directory trees containing links before copying.
                if let e = fm.enumerator(at: s, includingPropertiesForKeys: [.isSymbolicLinkKey]) {
                    for case let child as URL in e {
                        _ = try checked(child)
                    }
                }
                try fm.copyItem(at: s, to: d)
                undoAction = { [self] in
                    let safe = try checked(d)
                    guard confirm("Move copied item \(safe.path) to Trash?") else { return }
                    try fm.trashItem(at: safe, resultingItemURL: nil)
                }
            } else if kind == "move" || kind == "rename" {
                try fm.moveItem(at: s, to: d)
                undoAction = { [self] in
                    let from = try checked(d)
                    let to = try checked(s)
                    guard !fm.fileExists(atPath: to.path) else { throw failure("Original path is occupied.") }
                    try fm.moveItem(at: from, to: to)
                }
            } else { throw failure("Unknown action.") }
        }
        status = "Action completed"
        try search("")
    }
    func organize(_ folder: URL) throws {
        let dir = try checked(folder)
        guard (try dir.resourceValues(forKeys: [.isDirectoryKey])).isDirectory == true else { throw failure("Select a folder.") }
        let items = try fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey], options: [.skipsHiddenFiles])
        var plan: [(URL, URL)] = []
        for item in items {
            let v = try item.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
            guard v.isRegularFile == true, v.isSymbolicLink != true else { continue }
            let ext = item.pathExtension.lowercased()
            let category = ext.isEmpty ? "No Extension" : ext
            let target = try checked(dir.appendingPathComponent(category, isDirectory: true).appendingPathComponent(item.lastPathComponent))
            guard !fm.fileExists(atPath: target.path) else { continue }
            plan.append((try checked(item), target))
        }
        guard !plan.isEmpty else { status = "Nothing to organize."; return }
        guard confirm(plan.map { "\($0.0.lastPathComponent) → \($0.1.path)" }.joined(separator: "\n")) else { return }
        var moved: [(URL, URL)] = []
        var created: [URL] = []
        do {
            for (source, target) in plan {
                _ = try checked(source)
                _ = try checked(target)
                let parent = target.deletingLastPathComponent()
                if !fm.fileExists(atPath: parent.path) {
                    try fm.createDirectory(at: parent, withIntermediateDirectories: false)
                    created.append(parent)
                }
                try fm.moveItem(at: source, to: target)
                moved.append((source, target))
            }
        } catch {
            for (source, target) in moved.reversed() {
                if (try? checked(target)) != nil, (try? checked(source)) != nil, !fm.fileExists(atPath: source.path) {
                    try? fm.moveItem(at: target, to: source)
                }
            }
            for folder in created.reversed() {
                if (try? checked(folder)) != nil, (try? fm.contentsOfDirectory(atPath: folder.path).isEmpty) == true { try? fm.removeItem(at: folder) }
            }
            throw error
        }
        let savedMoves = moved
        let savedFolders = created
        undoAction = { [self] in
            for (source, target) in savedMoves {
                _ = try checked(source)
                _ = try checked(target)
                guard !fm.fileExists(atPath: source.path), fm.fileExists(atPath: target.path) else { throw failure("An organized file has changed location.") }
            }
            for (source, target) in savedMoves { try fm.moveItem(at: target, to: source) }
            for folder in savedFolders.reversed() {
                _ = try checked(folder)
                if try fm.contentsOfDirectory(atPath: folder.path).isEmpty { try fm.removeItem(at: folder) }
            }
        }
        status = "Organized \(moved.count) files."
        try search("")
    }
    func create(_ text: String, at url: URL) throws {
        let u = try checked(url)
        guard !fm.fileExists(atPath: u.path) else { throw failure("File already exists.") }
        guard confirm("Create \(u.path)?") else { return }
        _ = try checked(u)
        try Data(text.utf8).write(to: u, options: .withoutOverwriting)
        undoAction = { [self] in
            let safe = try checked(u)
            guard confirm("Move created file \(safe.path) to Trash?") else { return }
            try fm.trashItem(at: safe, resultingItemURL: nil)
        }
        status = "Created \(u.lastPathComponent)"
    }
    func undo() throws {
        guard let action = undoAction else { throw failure("Nothing to undo.") }
        guard confirm("Undo the last file action?") else { return }
        try action()
        undoAction = nil
        status = "Undo completed"
        if !roots.isEmpty { try search("") }
    }
    func save(_ text: String, name: String) throws -> String {
        let p = NSSavePanel()
        p.nameFieldStringValue = (name as NSString).lastPathComponent
        guard p.runModal() == .OK, let u = p.url else { return "Save cancelled." }
        guard !fm.fileExists(atPath: u.path) else { throw failure("Existing files cannot be overwritten.") }
        try Data(text.utf8).write(to: u, options: .withoutOverwriting)
        NSWorkspace.shared.activateFileViewerSelecting([u])
        return "Saved \(u.path)"
    }
    func handle(_ text: String) async throws -> String? {
        let parts = text.split(separator: "|", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        guard let command = parts.first?.lowercased() else { return nil }
        switch command {
        case "list", "search":
            try search(parts.count > 1 ? parts[1] : "")
            return ([status] + results.map(\.path)).joined(separator: "\n")
        case "read":
            guard parts.count > 1 else { throw failure("Use read | path.") }
            return try read(path(parts[1]))
        case "reveal":
            guard parts.count > 1 else { throw failure("Use reveal | path.") }
            try reveal(path(parts[1]))
        case "create":
            guard parts.count > 2 else { throw failure("Use create | path | text.") }
            try create(parts.dropFirst(2).joined(separator: " | "), at: path(parts[1]))
        case "copy", "move", "rename":
            guard parts.count > 2 else { throw failure("Use action | source | destination.") }
            try action(command, path(parts[1]), path(parts[2]))
        case "trash":
            guard parts.count > 1 else { throw failure("Use trash | path.") }
            try action(command, path(parts[1]))
        case "organize":
            guard parts.count > 1 else { throw failure("Use organize | folder.") }
            try organize(path(parts[1]))
        case "undo files": try undo()
        default: return nil
        }
        return status.isEmpty ? "Done or cancelled." : status
    }
    func perform(_ work: () throws -> Void) {
        do { try work() } catch { status = error.localizedDescription }
    }
}

struct FilesPanel: View {
    @ObservedObject var files: FileTools
    @State private var query = ""
    @State private var selected: URL?
    @State private var destination = ""
    @State private var contents = ""
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Button("Add folder") { files.chooseFolder() }
                Spacer()
                Button("Undo") { files.perform { try files.undo() } }
            }
            ForEach(files.roots, id: \.self) { root in
                HStack {
                    Text(root.path).lineLimit(1).truncationMode(.middle)
                    Spacer()
                    Button("Organize") { files.perform { try files.organize(root) } }
                    Button("Revoke") { files.revoke(root) }
                }
            }
            HStack {
                TextField("Filename search", text: $query).onSubmit { files.perform { try files.search(query) } }
                Button("Search") { files.perform { try files.search(query) } }
            }
            List(files.results, id: \.self, selection: $selected) { url in
                Text(url.path).lineLimit(1).truncationMode(.middle).tag(url)
            }.frame(minHeight: 100)
            .overlay {
                if files.results.isEmpty {
                    ContentUnavailableView("No files listed", systemImage: "folder", description: Text("Search by name, or add a folder first."))
                }
            }
            if selected != nil {
                HStack {
                    Button("Preview") { if let selected { files.perform { _ = try files.read(selected) } } }
                    Button("Reveal") { if let selected { files.perform { try files.reveal(selected) } } }
                    Button("Trash") { if let selected { files.perform { try files.action("trash", selected) } } }
                }
            }
            DisclosureGroup("Copy, move or create") {
                VStack(alignment: .leading, spacing: 8) {
                    TextField("Destination absolute path", text: $destination)
                    HStack {
                        ForEach(["copy", "move", "rename"], id: \.self) { kind in
                            Button(kind.capitalized) {
                                if let selected { files.perform { try files.action(kind, selected, URL(fileURLWithPath: destination)) } }
                            }
                        }
                    }.disabled(selected == nil || destination.isEmpty)
                    TextField("New file text", text: $contents)
                    Button("Create at destination") {
                        files.perform {
                            guard destination.hasPrefix("/") else { throw NSError(domain: "Files", code: 1, userInfo: [NSLocalizedDescriptionKey: "Use an absolute destination path."]) }
                            try files.create(contents, at: URL(fileURLWithPath: destination))
                        }
                    }.disabled(destination.isEmpty)
                }
            }
            if !files.preview.isEmpty {
                ScrollView { Text(files.preview).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading) }.frame(maxHeight: 160)
            }
            if !files.status.isEmpty { Text(files.status).font(.caption) }
        }
    }
}
