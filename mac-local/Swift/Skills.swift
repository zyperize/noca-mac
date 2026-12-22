import AppKit
import Contacts

/// Layer 1: deterministic Mac skills. No model call. `arg` comes from planner.py, e.g. "volume up", "quit Safari".
enum Skill: Equatable {
    case volumeStep(Int), volumeSet(Int), mute(Bool)
    case dark(Bool?)                // nil = toggle
    case screenshot, minimiseAll, lock
    case closeWindows(String?)      // nil = frontmost app
    case hide(String), quit(String), switchTo(String)
    case press(String, String)      // control name, app
    case type(String, String)       // text, app

    static func parse(_ arg: String) -> Skill? {
        let w = arg.trimmingCharacters(in: .whitespaces).split(separator: " ", maxSplits: 1).map(String.init)
        guard let verb = w.first?.lowercased() else { return nil }
        let rest = w.count > 1 ? w[1].trimmingCharacters(in: .whitespaces) : ""
        func app(_ s: String) -> String? { s.range(of: #"^[\p{L}\p{N}][\p{L}\p{N} .&'’+-]{0,59}$"#, options: .regularExpression) == nil ? nil : s }
        switch (verb, rest.lowercased()) {
        case ("volume","up"): return .volumeStep(10)
        case ("volume","down"): return .volumeStep(-10)
        case ("volume","mute"): return .mute(true)
        case ("volume","unmute"): return .mute(false)
        case ("volume", _) where rest.lowercased().hasPrefix("set "):
            guard let n = Int(rest.dropFirst(4).trimmingCharacters(in: .whitespaces)), (0...100).contains(n) else { return nil }
            return .volumeSet(n)
        case ("dark","on"): return .dark(true)
        case ("dark","off"): return .dark(false)
        case ("dark","toggle"): return .dark(nil)
        case ("screenshot",""): return .screenshot
        case ("minimise",""), ("minimize",""): return .minimiseAll
        case ("lock",""): return .lock
        case ("close", _) where rest.lowercased().hasPrefix("windows"):
            let name = rest.dropFirst(7).trimmingCharacters(in: .whitespaces)
            return name.isEmpty ? .closeWindows(nil) : app(name).map { .closeWindows($0) }
        case ("press", _):
            let bits = rest.components(separatedBy: " | ")
            guard bits.count == 2, bits[0].count <= 60, !bits[0].isEmpty, let a = app(bits[1]) else { return nil }
            return .press(bits[0], a)
        case ("type", _):
            let bits = rest.components(separatedBy: " | ")
            guard bits.count == 2, !bits[0].isEmpty, bits[0].count <= 500, let a = app(bits[1]) else { return nil }
            return .type(bits[0], a)
        case ("hide",_): return app(rest).map { .hide($0) }
        case ("quit",_): return app(rest).map { .quit($0) }
        case ("switch",_): return app(rest).map { .switchTo($0) }
        default: return nil
        }
    }

    /// Needs the user's OK unless Auto mode is on.
    var destructive: Bool {
        switch self { case .quit, .closeWindows, .lock: return true; default: return false }
    }

    var summary: String {
        switch self {
        case .quit(let a): return "Quit \(a)"
        case .closeWindows(let a): return "Close all windows of \(a ?? "the front app")"
        case .lock: return "Lock the screen"
        default: return "\(self)"
        }
    }
}

enum Skills {
    static func escape(_ s: String) -> String { s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") }

    /// AppleScript for a skill. `front` is the frontmost non-NOCA app, resolved by the caller.
    static func script(_ skill: Skill, front: String?) throws -> String {
        switch skill {
        case .volumeStep(let d):
            return "set v to (output volume of (get volume settings)) + (\(d))\nif v > 100 then set v to 100\nif v < 0 then set v to 0\nset volume output volume v\nreturn \"Volume \" & v & \"%\""
        case .volumeSet(let n):
            return "set volume output volume \(n)\nreturn \"Volume \(n)%\""
        case .mute(let on):
            return on ? "set volume with output muted\nreturn \"Muted\"" : "set volume without output muted\nreturn \"Unmuted\""
        case .dark(let on):
            let value = on.map { $0 ? "true" : "false" } ?? "not dark mode"
            return "tell application \"System Events\" to tell appearance preferences\nset dark mode to \(value)\nreturn \"Dark mode \" & (dark mode as text)\nend tell"
        case .closeWindows(let name):
            guard let app = name ?? front else { throw ActionError("Which app? Switch to it first or name it, e.g. “close all windows in Safari”.") }
            return "tell application \"System Events\" to tell process \"\(escape(app))\"\nset n to count of windows\nrepeat with w in (reverse of (get every window))\ntry\nclick (first button of w whose subrole is \"AXCloseButton\")\nend try\nend repeat\nreturn \"Closed \" & n & \" windows of \(escape(app))\"\nend tell"
        case .minimiseAll:
            return "tell application \"System Events\"\nrepeat with p in (every process whose background only is false)\ntry\nset value of attribute \"AXMinimized\" of every window of p to true\nend try\nend repeat\nend tell\nreturn \"Minimised all windows\""
        case .hide(let a):
            return "tell application \"System Events\" to set visible of process \"\(escape(a))\" to false\nreturn \"Hid \(escape(a))\""
        case .quit(let a):
            return "tell application \"\(escape(a))\" to quit\nreturn \"Quit \(escape(a))\""
        case .switchTo(let a):
            return "tell application \"\(escape(a))\" to activate\nreturn \"Switched to \(escape(a))\""
        case .lock:
            return "tell application \"System Events\" to keystroke \"q\" using {control down, command down}\nreturn \"Locked the screen\""
        case .screenshot, .type, .press: return ""
        }
    }

    /// Labels NOCA never presses for you, whichever way it finds the control.
    static let blockedWords = ["pay", "buy", "purchase", "send", "post", "publish", "submit", "transfer", "delete", "remove", "erase", "place order", "checkout", "confirm", "allow", "grant", "authorize", "accept", "agree", "install", "unlock"]
    static let blocked = #"(?i)\b("# + blockedWords.joined(separator: "|") + #")\b"#

    /// Letters that look like Latin ones. Capitals have their own entries: "Р" looks like P, "Н" like H.
    private static let lookalikes: [Character: Character] = {
        var map: [Character: Character] = [:]
        for (odd, latin) in [("аеорсухѕіјԁոοαεικνυρτμɑı", "aeopcyxsijdnoaeikvuptuai"),
                             ("АВЕКМНОРСТУХЅІЈ", "abekmhopctyxsij"), ("ΑΒΕΖΗΙΚΜΝΟΡΤΥΧ", "abezhikmnoptyx"),
                             ("ᴀʙᴄᴅᴇꜰɢʜɪᴊᴋʟᴍɴᴏᴘʀꜱᴛᴜᴠᴡʏᴢ", "abcdefghijklmnoprstuvwyz")] {
            for (o, l) in zip(odd, latin) { map[o] = l }
        }
        // boxed and circled letters that Unicode does not reduce to plain ones
        for start in [0x1F150, 0x1F170] {
            for n in 0..<26 { map[Character(Unicode.Scalar(UInt32(start + n))!)] = Character(Unicode.Scalar(UInt8(97 + n))) }
        }
        return map
    }()

    /// Is this a label NOCA must not press, even when hidden or look-alike characters disguise it?
    /// ponytail: English words only; translated labels ("Envoyer", "送信") are not caught.
    static func isBlocked(_ label: String) -> Bool {
        func has(_ s: String) -> Bool { s.range(of: blocked, options: .regularExpression) != nil }
        func spaced(_ s: String, _ separators: String) -> String { s.replacingOccurrences(of: separators, with: " ", options: .regularExpression) }
        if has(label) || has(spaced(label, "[^A-Za-z0-9]+")) { return true }
        // A hidden character may sit inside a word ("S·end") or between two ("Send·Now"), so read it both ways.
        for gap in ["", " "] {
            var seen = ""
            for c in label.unicodeScalars {
                let p = c.properties
                let hidden = p.isDefaultIgnorableCodePoint || (!p.isWhitespace && [.format, .control].contains(p.generalCategory))
                if hidden { seen += gap } else { seen.unicodeScalars.append(c) }
            }
            seen = seen.precomposedStringWithCompatibilityMapping
            let plain = String(seen.map { lookalikes[$0] ?? $0 }).lowercased().folding(options: .diacriticInsensitive, locale: Locale(identifier: "en_US_POSIX"))
            let words = spaced(String(plain.map { lookalikes[$0] ?? $0 }), #"[^\p{L}\p{N}]+"#)
            // "S e n d"
            if has(words) || has(words.replacingOccurrences(of: #"\b(\p{L}) (?=\p{L}\b)"#, with: "$1", options: .regularExpression)) { return true }
            // One word mixing Latin with Cyrillic or Greek is a disguise, except units like "µs" and "Δx".
            // Other mixes ("送信する", "Appleでサインイン") are normal.
            let mixed = seen.replacingOccurrences(of: "[μΔ]", with: "", options: .regularExpression)
            if mixed.range(of: #"(?=\p{L}*\p{Latin})(?=\p{L}*[\p{Cyrillic}\p{Greek}])\p{L}+"#, options: .regularExpression) != nil { return true }
        }
        return false
    }

    static func text(_ e: AXUIElement, _ attr: String) -> String {
        var v: CFTypeRef?
        return AXUIElementCopyAttributeValue(e, attr as CFString, &v) == .success ? (v as? String ?? "") : ""
    }

    static func list(_ e: AXUIElement, _ attr: String) -> [AXUIElement] {
        var v: CFTypeRef?
        return AXUIElementCopyAttributeValue(e, attr as CFString, &v) == .success ? (v as? [AXUIElement] ?? []) : []
    }

    static func isButton(_ e: AXUIElement) -> Bool {
        ["AXButton", "AXCheckBox", "AXRadioButton", "AXMenuButton", "AXPopUpButton"].contains(text(e, kAXRoleAttribute))
    }

    /// The control's own labels and the text drawn inside it decide, not just the name that was asked for.
    static func isBlocked(_ e: AXUIElement) -> Bool {
        if [kAXTitleAttribute, kAXDescriptionAttribute, kAXHelpAttribute, kAXIdentifierAttribute].contains(where: { isBlocked(text(e, $0)) }) { return true }
        var queue = [e], at = 0
        while at < queue.count, at < 40 {
            let part = queue[at]; at += 1
            if text(part, kAXRoleAttribute) == kAXStaticTextRole, [kAXValueAttribute, kAXTitleAttribute, kAXDescriptionAttribute].contains(where: { isBlocked(text(part, $0)) }) { return true }
            queue += list(part, kAXChildrenAttribute)
        }
        return false
    }

    /// Presses a named button in an app's front window through Accessibility, so the app can stay in the background.
    static func press(_ label: String, in app: String) async throws -> String {
        guard !isBlocked(label) else { throw ActionError("I won’t press “\(label)” for you. Do that one yourself.") }
        guard AXIsProcessTrusted() else {
            throw needs(.accessibility, "Switch NOCA Mac on under Accessibility in the Settings window I just opened, then quit and reopen NOCA Mac so macOS applies it, and ask again.")
        }
        guard let run = NSWorkspace.shared.runningApplications.first(where: { $0.localizedName?.caseInsensitiveCompare(app) == .orderedSame }) else {
            return "\(app) isn’t open. Open it first."
        }
        let pid = run.processIdentifier
        return try await Task.detached { try pressNow(label, app, pid) }.value
    }

    private static func pressNow(_ label: String, _ app: String, _ pid: pid_t) throws -> String {
        let root = AXUIElementCreateApplication(pid), deadline = Date().addingTimeInterval(10)
        AXUIElementSetMessagingTimeout(root, 2)
        var window: AXUIElement?
        for _ in 0..<10 {
            window = list(root, kAXWindowsAttribute).first
            if window != nil || Date() > deadline { break }
            Thread.sleep(forTimeInterval: 0.3)  // an app that was just opened
        }
        guard let window else { throw ActionError("I can’t see an open window for that app on this desktop. If it is on another desktop or full screen, switch to it and ask again.") }
        var queue = [window], at = 0
        while at < queue.count, at < 5000, Date() < deadline {
            let e = queue[at]; at += 1
            if isButton(e), [kAXTitleAttribute, kAXDescriptionAttribute].contains(where: { text(e, $0).caseInsensitiveCompare(label) == .orderedSame }) {
                if isBlocked(e) { return "I won’t press that one for you. Do it yourself." }
                let r = AXUIElementPerformAction(e, kAXPressAction as CFString)
                // SwiftUI apps often report cannotComplete although the press went through.
                return r == .success || r == .cannotComplete ? "Pressed \(label) in \(app)" : "\(app) wouldn’t let me press \(label)."
            }
            queue += list(e, kAXChildrenAttribute)
        }
        return "I couldn’t find a control called \(label) in \(app)."
    }

    /// Registers NOCA Mac in the right Privacy list (shows the system prompt) so the user only has to flip the switch.
    static func needs(_ t: NeedsUser.Target, _ why: String) -> NeedsUser {
        DispatchQueue.main.async {
            if t == .screenRecording { _ = CGRequestScreenCaptureAccess() }
            else if t == .accessibility { _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary) }
        }
        return NeedsUser(t, why)
    }

    /// Runs off the main thread with a hard timeout so a stuck osascript can never freeze the UI.
    static func run(_ skill: Skill, front: String?) async throws -> String {
        let script = try script(skill, front: front)
        let isShot = skill == .screenshot
        return try await withCheckedThrowingContinuation { cont in
            DispatchQueue.global(qos: .userInitiated).async {
                let p = Process(), out = Pipe(), err = Pipe()
                if isShot {
                    let f = DateFormatter()
                    f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd 'at' HH.mm.ss"
                    let path = NSHomeDirectory() + "/Desktop/Screenshot \(f.string(from: Date())).png"
                    p.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
                    p.arguments = ["-x", path]
                } else {
                    p.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
                    p.arguments = ["-e", script]
                }
                p.standardOutput = out; p.standardError = err
                do { try p.run() } catch { return cont.resume(throwing: ActionError("Couldn’t run the skill.")) }
                DispatchQueue.global().asyncAfter(deadline: .now() + 10) { if p.isRunning { p.terminate() } }
                p.waitUntilExit()
                let o = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
                let e = String(decoding: err.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
                if p.terminationStatus != 0 {
                    let detail = e.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: "\n").first.map { String($0.prefix(120)) } ?? ""
                    if isShot { return cont.resume(throwing: Skills.needs(.screenRecording, "Switch NOCA Mac on under Screen Recording in the Settings window I just opened, then quit and reopen NOCA Mac so macOS applies it, and ask again.")) }
                    if e.contains("Invalid index") || e.contains("-1728") { return cont.resume(throwing: ActionError("I can’t see an open window for that app on this desktop. If it is on another desktop or full screen, switch to it and ask again.")) }
                    if e.contains("-1743") { return cont.resume(throwing: Skills.needs(.automation, "Switch NOCA Mac on under Automation ▸ System Events in the Settings window I just opened, then quit and reopen NOCA Mac so macOS applies it, and ask again.")) }
                    if e.contains("-1719") || e.contains("-25211") || e.contains("not allowed") || e.contains("assistive") || detail.isEmpty {
                        return cont.resume(throwing: Skills.needs(.accessibility, "Switch NOCA Mac on under Accessibility in the Settings window I just opened, then quit and reopen NOCA Mac so macOS applies it, and ask again."))
                    }
                    return cont.resume(throwing: ActionError("That didn’t work: " + detail))
                }
                cont.resume(returning: isShot ? "Saved a screenshot to your Desktop." : (o.isEmpty ? "Done." : o))
            }
        }
    }
}

@MainActor extension Session {
    func runSkill(_ arg: String) async throws -> String {
        guard let skill = Skill.parse(arg) else { throw ActionError("I don’t know how to do “\(arg)”.") }
        if skill.destructive {
            guard approvePlan("\(skill.summary)?", "This acts on your Mac directly.") else { return "Cancelled." }
        }
        // The frontmost app is NOCA itself while the user types here, so fall back to the last other app.
        let me = Bundle.main.bundleIdentifier
        let frontApp = NSWorkspace.shared.frontmostApplication
        let front = (frontApp?.bundleIdentifier == me ? MacTools.target : frontApp)?.localizedName
        if case .type(let text, let app) = skill { busy = "Typing in \(app)…"; return try await Typing.insert(text, in: app) }
        busy = "Running skill…"
        if case .press(let label, let app) = skill {
            let result = try await Skills.press(label, in: app)
            guard result.hasPrefix("I couldn’t find a control") else { return result }
            // The Accessibility tree had no control with that name: read the window instead.
            busy = "Reading the \(app) window…"
            return try await Ocr.press(label, in: app)
        }
        return try await Skills.run(skill, front: front)
    }
}

@MainActor extension Session {
    /// "Name | body": find the contact, open a Messages draft addressed to them. Never sends; the user presses Return.
    func composeText(_ arg: String) async throws -> String {
        let parts = arg.split(separator: "|", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
        guard let name = parts.first, !name.isEmpty else { throw ActionError("Who should I text?") }
        let body = parts.count > 1 ? parts[1] : ""
        let store = CNContactStore()
        guard (try? await store.requestAccess(for: .contacts)) == true else {
            throw NeedsUser(.contacts, "Switch NOCA Mac on under Contacts in the Settings window I just opened, then quit and reopen NOCA Mac so macOS applies it, and ask again.")
        }
        let keys = [CNContactGivenNameKey, CNContactFamilyNameKey, CNContactNicknameKey, CNContactPhoneNumbersKey, CNContactEmailAddressesKey] as [CNKeyDescriptor]
        let q = name.lowercased()
        var hits: [CNContact] = []
        try store.enumerateContacts(with: CNContactFetchRequest(keysToFetch: keys)) { c, _ in
            let full = (c.givenName + " " + c.familyName).lowercased()
            if full == q || c.givenName.lowercased() == q || c.nickname.lowercased() == q || (q.contains(" ") && full.contains(q)) { hits.append(c) }
        }
        let exact = hits.filter { ($0.givenName + " " + $0.familyName).lowercased() == q }
        if exact.count == 1 { hits = exact }
        guard !hits.isEmpty else { return "I couldn’t find “\(name)” in your Contacts." }
        guard hits.count == 1, let c = hits.first else {
            choices = hits.prefix(5).map { h in
                let n = (h.givenName + " " + h.familyName).trimmingCharacters(in: .whitespaces)
                return Choice(title: n, detail: h.phoneNumbers.first?.value.stringValue ?? h.emailAddresses.first.map { String($0.value) } ?? "No number", summary: "Text \(n)" + (body.isEmpty ? "" : ": " + body), command: "text " + n + (body.isEmpty ? "" : " saying " + body))
            }
            return "Which one did you mean?"
        }
        let who = (c.givenName + " " + c.familyName).trimmingCharacters(in: .whitespaces)
        guard let to = c.phoneNumbers.first?.value.stringValue ?? c.emailAddresses.first.map({ String($0.value) }) else {
            return "\(who) has no phone number or email in Contacts."
        }
        guard approvePlan("Open a Messages draft to \(who)?", body.isEmpty ? "(empty draft)" : body) else { return "Cancelled." }
        var u = URLComponents()
        u.scheme = "sms"; u.path = to.filter { !$0.isWhitespace && $0 != "(" && $0 != ")" && $0 != "-" }
        if !body.isEmpty { u.queryItems = [URLQueryItem(name: "body", value: body)] }
        let cfg = NSWorkspace.OpenConfiguration()
        cfg.activates = focusSteal
        guard let url = u.url, (try? await NSWorkspace.shared.open(url, configuration: cfg)) != nil else { return "Messages couldn’t open the draft." }
        return "Opened a Messages draft to \(who)" + (body.isEmpty ? "." : ". Check it and press Return to send.")
    }
}
