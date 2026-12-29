import AppKit

/// "new window in Safari": finds the command in the running app's own menus and chooses it. No model call.
/// ponytail: English menus only, because the blocked words are English; an app in another language is left to the router.
enum Menus {
    struct Item: Equatable {
        let path: String  // "Format > Font > Bold"
        var enabled = true
        var name: String { path.components(separatedBy: " > ").last ?? path }
    }
    enum Match: Equatable { case none, one(Item), several([Item]), refused(Item) }

    /// Never chosen, on top of the words no button press may have.
    private static let blocked = #"(?i)\b("# + (Skills.blockedWords + ["trash", "empty", "clear", "reset", "revert", "discard", "push", "sign out", "log out", "shut down", "restart"]).joined(separator: "|") + #")\b"#
    static func isBlocked(_ path: String) -> Bool { Skills.isBlocked(path, words: blocked) }

    /// The item's internal name says what it does even when its title does not: "deleteMessages:" → "delete Messages".
    static func isBlocked(id: String) -> Bool { isBlocked(id.replacingOccurrences(of: "([a-z])([A-Z])", with: "$1 $2", options: .regularExpression)) }

    /// Both, because Indonesian and Malay menus also say "Edit".
    static func isEnglish(_ bar: [String]) -> Bool { bar.contains("Edit") && bar.contains("Window") }

    /// These list page titles, file names or other apps' commands, not this app's own.
    private static let skipped: Set = ["services", "history", "bookmarks", "favorites", "tab", "profiles", "open recent", "recent items", "recently closed", "recent folders"]

    static func words(_ s: String) -> [String] {
        s.lowercased().replacingOccurrences(of: "[’']", with: "", options: .regularExpression)
            .components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }
    }

    /// "make a new window in Safari" → (["new", "window"], "Safari"), if that app is one of `running`.
    static func request(_ text: String, running: [String]) -> (words: [String], app: String)? {
        guard text.count <= 80, !text.contains("|"), let cut = text.range(of: " in ", options: [.caseInsensitive, .backwards]) else { return nil }
        let wanted = words(String(text[cut.upperBound...])).joined()
        guard !wanted.isEmpty,
              let app = running.first(where: { words($0).joined() == wanted }) ?? running.first(where: { words($0).last == wanted }) else { return nil }
        let filler: Set = ["please", "make", "do", "a", "an", "the", "this", "it"]
        let w = words(String(text[..<cut.lowerBound])).filter { !filler.contains($0) }
        return (1...6).contains(w.count) ? (w, app) : nil
    }

    static func match(_ wanted: [String], _ items: [Item]) -> Match {
        var seen = Set<String>()
        // enabled first, so of two items with one path the usable one is kept
        let hits = (items.filter(\.enabled) + items.filter { !$0.enabled }).filter { Set(wanted).isSubset(of: words($0.name)) && seen.insert($0.path).inserted }
        let exact = hits.filter { words($0.name) == wanted }
        let pool = exact.isEmpty ? hits : exact, safe = pool.filter { !isBlocked($0.path) }
        guard let first = safe.first else { return pool.first.map { .refused($0) } ?? .none }
        return exact.isEmpty || safe.count > 1 ? .several(Array(safe.prefix(5))) : .one(first)
    }

    private static let slow = ActionError("That app isn’t answering right now. Try again in a moment.")
    private typealias Entry = (role: String, title: String, enabled: Bool, id: String, kids: [AXUIElement], notes: [String])

    /// Throws when the app does not answer in time; nil when the item is gone.
    private static func read(_ e: AXUIElement) throws -> Entry? {
        var v: CFArray?
        let names = [kAXRoleAttribute, kAXTitleAttribute, kAXEnabledAttribute, kAXIdentifierAttribute, kAXChildrenAttribute, kAXHelpAttribute, kAXDescriptionAttribute] as CFArray
        AXUIElementSetMessagingTimeout(e, 1)
        let r = AXUIElementCopyMultipleAttributeValues(e, names, [], &v)
        if r == .cannotComplete { throw slow }
        guard r == .success, let a = v as? [Any], a.count == 7 else { return nil }
        return (a[0] as? String ?? "", a[1] as? String ?? "", a[2] as? Bool ?? false, a[3] as? String ?? "", a[4] as? [AXUIElement] ?? [], [a[5], a[6]].compactMap { $0 as? String })
    }

    /// Reads the closed menus; nothing opens on screen. With `only`, walks just that path.
    /// Throws rather than return half a menu, so a missing match is never a guess.
    static func items(_ pid: pid_t, only: String? = nil) throws -> [(item: Item, element: AXUIElement)] {
        let app = AXUIElementCreateApplication(pid), deadline = Date().addingTimeInterval(10)
        AXUIElementSetMessagingTimeout(app, 1)
        var bar: CFTypeRef?
        while true {
            let r = AXUIElementCopyAttributeValue(app, kAXMenuBarAttribute as CFString, &bar)
            if r == .success { break }
            guard r == .cannotComplete else { return [] }  // no menu bar
            guard Date() < deadline else { throw slow }
            Thread.sleep(forTimeInterval: 0.2)
        }
        guard let bar else { return [] }
        var queue = [(bar as! AXUIElement, "")], at = 0, tops: [String] = []
        var found: [(item: Item, element: AXUIElement)] = []
        while at < queue.count, at < 2500 {
            guard Date() < deadline else { throw slow }
            let (e, parent) = queue[at]; at += 1
            let entry: Entry?
            do { entry = try read(e) } catch { queue.append((e, parent)); continue }  // busy or idle app: ask again later
            guard let x = entry else { continue }
            if x.role == kAXMenuRole || x.role == kAXMenuBarRole { queue += x.kids.map { ($0, parent) }; continue }
            if parent.isEmpty { tops.append(x.title) }
            let path = parent.isEmpty ? x.title : parent + " > " + x.title
            if x.title.isEmpty || skipped.contains(x.title.lowercased()) || (parent.isEmpty && x.title == "Apple") { continue }
            if x.id == "makeKeyAndOrderFront:" { continue }  // an open window's title
            if let only, only != path, !only.hasPrefix(path + " > ") { continue }
            if !x.kids.isEmpty { queue += x.kids.map { ($0, path) } }
            else if !parent.isEmpty { found.append((Item(path: path, enabled: x.enabled), e)) }
        }
        return isEnglish(tops) ? found : []
    }

    /// Finds the item again by its full path and chooses it, so a menu that changed since is never pressed by mistake.
    static func choose(_ path: String, _ app: String, _ pid: pid_t) throws -> String {
        guard !isBlocked(path) else { return refusal(path) }
        let give = Date().addingTimeInterval(3)
        var raised = false
        while true {
            let hits = try items(pid, only: path).filter { $0.item.path == path }
            guard let hit = hits.first(where: \.item.enabled) ?? hits.first else { return "\(app)’s menu has changed, so I stopped. Ask again." }
            if hit.item.enabled {
                // One last read of everything it says about itself. No answer throws, so silence never counts as safe.
                guard let now = try read(hit.element), now.enabled, !now.title.isEmpty, path.hasSuffix(" > " + now.title), now.kids.isEmpty else { return "\(app)’s menu has changed, so I stopped. Ask again." }
                guard !isBlocked(id: now.id), !now.notes.contains(where: { isBlocked($0) }) else { return "I won’t choose that one for you. Do it yourself." }
                let r = AXUIElementPerformAction(hit.element, kAXPressAction as CFString)
                guard r == .success || r == .cannotComplete else { return "\(app) wouldn’t let me choose \(hit.item.name)." }
                let opens = hit.item.name.hasSuffix("…") || hit.item.name.hasSuffix("...")
                return "Chose \(hit.item.name) in \(app)." + (opens ? " If it opened a window, finish there yourself." : "")
            }
            // Many items stay grey until their app is in front.
            // openApplication, because macOS ignores activate() while NOCA itself is not in front.
            if !raised, let url = NSRunningApplication(processIdentifier: pid)?.bundleURL {
                raised = true
                let config = NSWorkspace.OpenConfiguration()
                config.activates = true
                NSWorkspace.shared.openApplication(at: url, configuration: config)
            }
            guard Date() < give else { return "\(hit.item.name) is greyed out in \(app) right now." }
            Thread.sleep(forTimeInterval: 0.3)
        }
    }

    static func refusal(_ path: String) -> String { "I won’t choose “\(path)” for you. Do that one yourself." }
}

@MainActor extension Session {
    /// nil = not a menu command, so the router decides.
    func menuCommand(_ request: String) async throws -> String? {
        let apps = NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular && $0.processIdentifier != getpid() }
        func pid(_ name: String) -> pid_t? { apps.first { $0.localizedName == name }?.processIdentifier }
        // A card the user clicked: "menu | TextEdit | Format > Font > Bold"
        let card = request.components(separatedBy: " | ")
        if card.count > 2, card[0].lowercased() == "menu" {
            let path = card[2...].joined(separator: " | ")
            if Menus.isBlocked(path) { return Menus.refusal(path) }  // refused whether or not the app is open
            guard let id = pid(card[1]) else { return "\(card[1]) isn’t open. Open it first." }
            return try await chooseMenu(path, card[1], id)
        }
        guard AXIsProcessTrusted(), let ask = Menus.request(request, running: apps.compactMap(\.localizedName)), let id = pid(ask.app) else { return nil }
        busy = "Looking in \(ask.app)’s menus…"
        let found = try await Task.detached { Menus.match(ask.words, try Menus.items(id).map(\.item)) }.value
        try await checkpoint()
        switch found {
        case .none: return nil
        case .refused: return Menus.refusal(ask.words.joined(separator: " "))  // the item's own name can hold a file name
        case .one(let item): return try await chooseMenu(item.path, ask.app, id)
        case .several(let items):
            choices = items.map { Choice(title: $0.name, detail: $0.path, summary: "Choose \($0.path) in \(ask.app).", command: "menu | \(ask.app) | \($0.path)") }
            return "Which \(ask.app) menu command did you mean?"
        }
    }

    private func chooseMenu(_ path: String, _ app: String, _ pid: pid_t) async throws -> String {
        guard !Menus.isBlocked(path) else { return Menus.refusal(path) }
        guard AXIsProcessTrusted() else {
            throw ActionError("Switch NOCA Mac on under System Settings ▸ Privacy & Security ▸ Accessibility, then quit and reopen it and ask again.")
        }
        if !Set(Menus.words(path)).isDisjoint(with: ["close", "quit"]) {
            guard approvePlan("Choose \(path) in \(app)?", "This acts on your Mac directly.") else { return "Cancelled." }
        }
        busy = "Choosing a menu command in \(app)…"
        return try await Task.detached { try Menus.choose(path, app, pid) }.value
    }
}
