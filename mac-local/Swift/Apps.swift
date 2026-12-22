import AppKit
import ApplicationServices
import EventKit

@MainActor enum MacTools {
    static var target: NSRunningApplication?
    private static let store = EKEventStore()

    private static func runScript(_ source: String, args: [String]) throws -> String {
        guard let script = NSAppleScript(source: source) else { throw CocoaError(.coderInvalidValue) }
        var error: NSDictionary?
        script.compileAndReturnError(&error)
        if let error { throw NSError(domain: "MacTools", code: 1, userInfo: [NSLocalizedDescriptionKey: error.description]) }
        let event = NSAppleEventDescriptor(eventClass: AEEventClass(0x61736372), eventID: AEEventID(0x70736272), targetDescriptor: nil, returnID: AEReturnID(kAutoGenerateReturnID), transactionID: AETransactionID(kAnyTransactionID))
        event.setParam(NSAppleEventDescriptor(string: "performaction"), forKeyword: AEKeyword(0x736E616D))
        let list = NSAppleEventDescriptor.list()
        for (i, arg) in args.enumerated() { list.insert(NSAppleEventDescriptor(string: arg), at: i + 1) }
        event.setParam(list, forKeyword: AEKeyword(keyDirectObject))
        let result = script.executeAppleEvent(event, error: &error)
        if let error, (error[NSAppleScript.errorNumber] as? Int) == -1743 {
            throw NeedsUser(.automation, "Allow NOCA Mac to control the requested app, then resume.")
        }
        if let error { throw NSError(domain: "MacTools", code: 2, userInfo: [NSLocalizedDescriptionKey: error.description]) }
        return result.stringValue ?? "Done."
    }

    private static func frontControls() throws -> [(String, AXUIElement)] {
        guard AXIsProcessTrusted() else { throw NeedsUser(.accessibility, "Allow Accessibility for NOCA Mac. Switch to the target app and back before resuming.") }
        guard let app = target, !app.isTerminated else { throw ActionError("Switch to another app, then return to NOCA first.") }
        let root = AXUIElementCreateApplication(app.processIdentifier)
        var windows: CFTypeRef?
        guard AXUIElementCopyAttributeValue(root, kAXWindowsAttribute as CFString, &windows) == .success,
              let ws = windows as? [AXUIElement], let window = ws.first else { return [] }
        var result: [(String, AXUIElement)] = []
        var queue = [window]
        var visited = 0
        while !queue.isEmpty && visited < 500 {
            let item = queue.removeFirst()
            visited += 1
            var role: CFTypeRef?, title: CFTypeRef?, children: CFTypeRef?
            AXUIElementCopyAttributeValue(item, kAXRoleAttribute as CFString, &role)
            AXUIElementCopyAttributeValue(item, kAXTitleAttribute as CFString, &title)
            if let r = role as? String, let t = title as? String, !t.isEmpty,
               ["AXButton", "AXCheckBox", "AXPopUpButton"].contains(r) { result.append((t, item)) }
            AXUIElementCopyAttributeValue(item, kAXChildrenAttribute as CFString, &children)
            if let c = children as? [AXUIElement] { queue.append(contentsOf: c) }
        }
        return result
    }

    private static func confirmAction(_ command: String) -> Bool {
        if autoMode { return true }
        let alert = NSAlert()
        alert.messageText = "Confirm Mac action"
        alert.informativeText = command
        alert.addButton(withTitle: "Proceed")
        alert.addButton(withTitle: "Cancel")
        Attention.ping()
        defer { Attention.clear() }
        return alert.runModal() == .alertFirstButtonReturn
    }

    static let noApp = "Installed app not found."
    static func handle(_ text: String) async throws -> String? {
        let command = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = command.lowercased()
        if lower.hasPrefix("open app ") {
            let name = String(command.dropFirst(9)).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty else { return "Specify an installed app name." }
            guard !name.contains("/") else { return "Use an installed app name." }
            let locations = ["/Applications", "/System/Applications", "/System/Applications/Utilities", NSHomeDirectory() + "/Applications"]
            let match = locations.lazy.compactMap { try? FileManager.default.contentsOfDirectory(at: URL(fileURLWithPath: $0), includingPropertiesForKeys: nil) }.flatMap { $0 }.first { $0.pathExtension == "app" && $0.deletingPathExtension().lastPathComponent.caseInsensitiveCompare(name) == .orderedSame }
            guard let url = match ?? NSWorkspace.shared.urlForApplication(withBundleIdentifier: name) else { return noApp }
            guard confirmAction(command + "\n" + url.path) else { return "Cancelled." }
            let config = NSWorkspace.OpenConfiguration()
            config.activates = focusSteal
            _ = try await NSWorkspace.shared.openApplication(at: url, configuration: config)
            return "Opened " + url.deletingPathExtension().lastPathComponent + "."
        }
        let scripts: [(String, String)] = [
            ("textedit document ", """
            on performaction(bodyText)
              tell application "TextEdit"
                make new document with properties {text:bodyText}
              end tell
              return "TextEdit document created."
            end performaction
            """),
            ("notes draft ", """
            on performaction(bodyText)
              tell application "Notes"
                make new note at folder "Notes" with properties {body:bodyText}
              end tell
              return "Note created."
            end performaction
            """),
            ("mail draft ", """
            on performaction(bodyText)
              tell application "Mail"
                set msg to make new outgoing message with properties {content:bodyText, visible:true}
              end tell
              return "Mail draft opened."
            end performaction
            """),
            ("messages draft ", """
            on performaction(bodyText)
              return "Messages has no supported draft API. Copy your text into Messages manually."
            end performaction
            """)
        ]
        for (prefix, script) in scripts where lower.hasPrefix(prefix) {
            let body = String(command.dropFirst(prefix.count))
            guard !body.isEmpty else { return "Provide text for the draft." }
            guard confirmAction(command) else { return "Cancelled." }
            if prefix == "messages draft " {
                guard let service = NSSharingService(named: .composeMessage), service.canPerform(withItems: [body]) else {
                    return "Messages composer is unavailable."
                }
                service.perform(withItems: [body])
                return "Messages composer opened."
            }
            let content = prefix == "notes draft " ? body
                .replacingOccurrences(of: "&", with: "&amp;")
                .replacingOccurrences(of: "<", with: "&lt;")
                .replacingOccurrences(of: ">", with: "&gt;")
                .replacingOccurrences(of: "\n", with: "<br>") : body
            return try runScript(script, args: [content])
        }
        if lower == "calendar today" {
            guard try await store.requestFullAccessToEvents() else { throw NeedsUser.calendar }
            let start = Calendar.current.startOfDay(for: Date())
            let end = Calendar.current.date(byAdding: .day, value: 1, to: start)!
            let events = store.events(matching: store.predicateForEvents(withStart: start, end: end, calendars: nil))
            return events.isEmpty ? "No events today." : events.map { "\($0.startDate.formatted(date: .omitted, time: .shortened)) — \($0.title ?? "Untitled")" }.joined(separator: "\n")
        }
        if lower.hasPrefix("calendar create ") {
            guard confirmAction(command) else { return "Cancelled." }
            let parts = String(command.dropFirst(16)).components(separatedBy: " | ")
            guard parts.count == 2, let date = ISO8601DateFormatter().date(from: parts[1]) else {
                return "Use calendar create TITLE | ISO8601_START (with timezone). Duration is one hour."
            }
            guard try await store.requestFullAccessToEvents() else { throw NeedsUser.calendar }
            guard let calendar = store.defaultCalendarForNewEvents else { return "Calendar access or default calendar unavailable." }
            let event = EKEvent(eventStore: store)
            event.title = parts[0]
            event.startDate = date
            event.endDate = date.addingTimeInterval(3600)
            event.calendar = calendar
            try store.save(event, span: .thisEvent)
            return "Calendar event created for one hour."
        }
        if lower == "inspect app controls" {
            return (target?.localizedName ?? "App") + "\n" + (try frontControls().map { $0.0 }.joined(separator: "\n"))
        }
        if lower.hasPrefix("click app control ") {
            let title = String(command.dropFirst(18))
            let controls = try frontControls().filter { $0.0 == title }
            guard controls.count == 1 else { return "Control missing or ambiguous." }
            guard title.range(of: #"(?i)\b(send|post|buy|pay|delete|erase|purchase|allow|grant|authorize|accept|agree|install|unlock|submit|publish|transfer|confirm)\b"#, options: .regularExpression) == nil else { return "Please use that control directly in the app." }
            guard confirmAction((target?.localizedName ?? "App") + " • " + command) else { return "Cancelled." }
            guard let fresh = try frontControls().first(where: { $0.0 == title }), CFEqual(fresh.1, controls[0].1) else { return "Window changed. Try again." }
            guard AXUIElementPerformAction(controls[0].1, kAXPressAction as CFString) == .success else { return "Could not press control." }
            return "Control pressed."
        }
        return nil
    }
}
