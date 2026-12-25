import AppKit
import AVFoundation
import Speech
import SwiftUI

/// Talk-to-it behaviour: stop on command, say what it is doing, and point at things on screen with a short explanation.
enum Spoken: Equatable {
    case stop, status, explain
    case point(name: String, app: String?)

    static func parse(_ text: String) -> Spoken? {
        let q = text.trimmingCharacters(in: CharacterSet(charactersIn: " .!?\n")).replacingOccurrences(of: "’", with: "'")
        func match(_ pattern: String) -> [String]? {
            guard let re = try? NSRegularExpression(pattern: "^(?:(?:hey|ok|okay|yo|noca|please|can you|can u)[, ]+)*(?:" + pattern + ")$", options: .caseInsensitive),
                  let m = re.firstMatch(in: q, range: NSRange(q.startIndex..., in: q)) else { return nil }
            return (1..<m.numberOfRanges).map { Range(m.range(at: $0), in: q).map { String(q[$0]) } ?? "" }
        }
        if match("(?:(?:wait|no|sky)[,.! ]+)*(?:(?:stop|cancel|abort|never ?mind|forget it|hold on)(?: it| that| please| now| everything| playing)?[,.! ]*)+") != nil { return .stop }
        if match("(?:what are (?:you|u) doing|what(?:'s| is) happening|status|what are you up to)(?: right now| now)?") != nil { return .status }
        if match("(?:what(?:'s| is)(?: this| that)|explain (?:this|that)|what does (?:this|that)(?: button| thing)? do)(?: here| button| thing)?") != nil { return .explain }
        let kind = "(button|menu|tab|icon|field|box|option|setting|slider|knob)"
        // "where is Paris" is a question for the web, so "where" needs a control word; "point to" and "highlight" do not.
        if let g = match("(?:point (?:to|at|out)|highlight)(?: the| my)? (.+?)(?: \(kind))?(?: in ([\\w ]+?))?") {
            return .point(name: g[0], app: g[2].isEmpty ? nil : g[2])
        }
        if let g = match("(?:where(?:'s| is)|show me where)(?: the)? (.+?) \(kind)(?: is)?(?: in ([\\w ]+?))?") {
            return .point(name: g[0], app: g[2].isEmpty ? nil : g[2])
        }
        return nil
    }
}

/// An on-screen element: its frame in global top-left coordinates and what Accessibility says about it.
struct ScreenThing {
    var frame: CGRect
    var role = "", name = "", help = "", value = "", app = ""

    var title: String { name.isEmpty ? (role.isEmpty ? "This" : role.capitalized) : name }
    var facts: String {
        var parts = ["\(role.isEmpty ? "Item" : role.capitalized) in \(app)."]
        if !help.isEmpty { parts.append(help) }
        if !value.isEmpty && value != name { parts.append("Current value: \(value.prefix(120))") }
        return parts.joined(separator: " ")
    }

    private static func string(_ e: AXUIElement, _ attr: String) -> String {
        var v: CFTypeRef?
        guard AXUIElementCopyAttributeValue(e, attr as CFString, &v) == .success else { return "" }
        return (v as? String) ?? (v as? NSNumber)?.stringValue ?? ""
    }

    init?(_ e: AXUIElement) {
        var p: CFTypeRef?, s: CFTypeRef?
        var point = CGPoint.zero, size = CGSize.zero
        guard AXUIElementCopyAttributeValue(e, kAXPositionAttribute as CFString, &p) == .success,
              AXUIElementCopyAttributeValue(e, kAXSizeAttribute as CFString, &s) == .success,
              AXValueGetValue(p as! AXValue, .cgPoint, &point), AXValueGetValue(s as! AXValue, .cgSize, &size),
              size.width > 1, size.height > 1 else { return nil }
        frame = CGRect(origin: point, size: size)
        role = Self.string(e, kAXRoleDescriptionAttribute)
        name = [kAXTitleAttribute, kAXDescriptionAttribute].map { Self.string(e, $0) }.first { !$0.isEmpty } ?? ""
        help = Self.string(e, kAXHelpAttribute)
        // never repeat what is typed into a password field
        value = Self.string(e, kAXSubroleAttribute) == "AXSecureTextField" ? "" : Self.string(e, kAXValueAttribute)
        if name.isEmpty && value.count < 60 { name = value }
        var pid: pid_t = 0
        AXUIElementGetPid(e, &pid)
        app = NSRunningApplication(processIdentifier: pid)?.localizedName ?? "this app"
    }

    static func underMouse() -> ScreenThing? {
        let at = CGEvent(source: nil)?.location ?? .zero
        var hit: AXUIElement?
        AXUIElementCopyElementAtPosition(AXUIElementCreateSystemWide(), Float(at.x), Float(at.y), &hit)
        return hit.flatMap(ScreenThing.init)
    }

    /// Breadth-first search of an app's windows and menu bar for a control whose label matches.
    static func find(_ name: String, pid: pid_t) -> ScreenThing? {
        let want = name.lowercased()
        var queue = [AXUIElementCreateApplication(pid)], at = 0
        var partial: ScreenThing?
        while at < queue.count && at < 2500 {
            let e = queue[at]; at += 1
            let labels = [kAXTitleAttribute, kAXDescriptionAttribute, kAXHelpAttribute].map { string(e, $0).lowercased() }
            if labels.contains(want), let thing = ScreenThing(e) { return thing }
            if partial == nil && labels.prefix(2).contains(where: { $0.contains(want) }) { partial = ScreenThing(e) }
            var children: CFTypeRef?
            // a closed menu has no position on screen, so do not walk into it
            if string(e, kAXRoleAttribute) != kAXMenuBarItemRole,
               AXUIElementCopyAttributeValue(e, kAXChildrenAttribute as CFString, &children) == .success {
                queue += children as? [AXUIElement] ?? []
            }
        }
        return partial
    }
}

private struct PointerCard: View {
    let title: String, text: String
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.system(size: 17, weight: .semibold)).lineLimit(2)
            Text(text).font(.system(size: 14)).foregroundStyle(.white.opacity(0.82)).lineSpacing(3).lineLimit(8)
        }
        .padding(14).frame(width: 300, alignment: .leading)
        .foregroundStyle(.white)
        .background(Color.black.opacity(0.86), in: RoundedRectangle(cornerRadius: 14))
    }
}

/// Click-through floating panels: a ring and card for pointing, and a small pill while NOCA is working.
@MainActor enum Overlay {
    private static var panels: [NSPanel] = []
    private static var pill: NSPanel?
    private static var dismiss: Task<Void, Never>?

    private static func panel(_ view: some View, _ frame: NSRect) -> NSPanel {
        let p = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.level = .statusBar
        p.backgroundColor = .clear
        p.isOpaque = false
        p.hasShadow = false
        p.ignoresMouseEvents = true
        p.hidesOnDeactivate = false
        p.isReleasedWhenClosed = false
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        p.contentView = NSHostingView(rootView: view)
        p.setFrame(frame, display: true)
        p.orderFrontRegardless()
        return p
    }

    static func point(_ thing: CGRect, title: String, text: String) {
        clear()
        guard let primary = NSScreen.screens.first else { return }
        // Accessibility counts from the top of the main screen, AppKit from the bottom.
        let target = NSRect(x: thing.minX, y: primary.frame.height - thing.maxY, width: thing.width, height: thing.height)
        let screen = NSScreen.screens.first { $0.frame.intersects(target) }?.visibleFrame ?? primary.visibleFrame
        let ring = target.insetBy(dx: -6, dy: -6)
        panels.append(panel(RoundedRectangle(cornerRadius: 9).strokeBorder(Color.accentColor, lineWidth: 3), ring))
        let size = NSHostingView(rootView: PointerCard(title: title, text: text)).fittingSize
        var origin = NSPoint(x: ring.midX - size.width / 2, y: ring.minY - size.height - 10)
        if origin.y < screen.minY { origin.y = ring.maxY + 10 }
        origin.x = min(max(origin.x, screen.minX + 8), screen.maxX - size.width - 8)
        origin.y = min(max(origin.y, screen.minY + 8), screen.maxY - size.height - 8)
        panels.append(panel(PointerCard(title: title, text: text), NSRect(origin: origin, size: size)))
        dismiss = Task {
            do { try await Task.sleep(for: .seconds(12)) } catch { return }
            clear()
        }
    }

    static func clear() {
        dismiss?.cancel()
        panels.forEach { $0.close() }
        panels = []
    }

    /// The reply, briefly, near the top of the screen when NOCA itself is in the background.
    static func say(_ reply: String) {
        guard panels.isEmpty, let screen = NSScreen.main?.visibleFrame else { return }  // a pointer card already says it
        let view = Text(reply.count > 160 ? reply.prefix(157) + "…" : Substring(reply))
            .font(.system(size: 14, weight: .medium)).foregroundStyle(.white).multilineTextAlignment(.center).lineLimit(3)
            .padding(.horizontal, 16).padding(.vertical, 10).frame(maxWidth: 420)
            .background(Color.black.opacity(0.86), in: RoundedRectangle(cornerRadius: 18)).fixedSize(horizontal: false, vertical: true)
        let size = NSHostingView(rootView: view).fittingSize
        panels.append(panel(view, NSRect(x: screen.midX - size.width / 2, y: screen.maxY - size.height - 44, width: size.width, height: size.height)))
        dismiss = Task {
            do { try await Task.sleep(for: .seconds(6)) } catch { return }
            clear()
        }
    }

    static func working(_ what: String) {
        pill?.close()
        pill = nil
        guard !what.isEmpty, let screen = NSScreen.main?.visibleFrame else { return }
        let view = HStack(spacing: 8) {
            Circle().fill(Color.accentColor).frame(width: 7, height: 7)
            Text(what).font(.system(size: 13, weight: .medium)).foregroundStyle(.white).lineLimit(1)
            Text("say “stop” or press Esc twice").font(.system(size: 12)).foregroundStyle(.white.opacity(0.6))
        }.padding(.horizontal, 14).padding(.vertical, 8).background(Color.black.opacity(0.86), in: Capsule()).fixedSize()
        let size = NSHostingView(rootView: view).fittingSize
        pill = panel(view, NSRect(x: screen.midX - size.width / 2, y: screen.maxY - size.height - 6, width: size.width, height: size.height))
    }
}

/// Listens only while NOCA is working, on this Mac only, for one word: stop.
@MainActor final class StopWord {
    private var audio: AVAudioEngine?
    private var task: SFSpeechRecognitionTask?

    func start(_ heard: @escaping @MainActor () -> Void) {
        guard audio == nil, let recognizer = SFSpeechRecognizer(), recognizer.supportsOnDeviceRecognition else { return }
        guard SFSpeechRecognizer.authorizationStatus() == .authorized,
              AVCaptureDevice.authorizationStatus(for: .audio) == .authorized else { return }
        let engine = AVAudioEngine()
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.requiresOnDeviceRecognition = true
        request.shouldReportPartialResults = true
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0 else { return }
        input.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in request.append(buffer) }
        guard (try? engine.start()) != nil else { input.removeTap(onBus: 0); return }
        audio = engine
        task = recognizer.recognitionTask(with: request) { result, _ in
            let words = result?.bestTranscription.segments.suffix(2).map { $0.substring.lowercased() } ?? []
            if words.contains("stop") { Task { @MainActor in heard() } }
        }
    }

    func stop() {
        task?.cancel()
        task = nil
        audio?.inputNode.removeTap(onBus: 0)
        audio?.stop()
        audio = nil
    }
}

extension Session {
    private static let stopWord = StopWord()
    private static var escapes: [Any] = []
    private static var lastEscape = Date.distantPast

    /// Shows the working pill and listens for "stop" or a double Escape while there is something to stop.
    func busyChanged() {
        #if !TESTING
        Overlay.working(busy)
        guard !busy.isEmpty else { Self.stopWord.stop(); return }
        // dictation owns the microphone, so do not open a second stream on top of it
        if !recording && !busy.localizedCaseInsensitiveContains("microphone") && busy != "Transcribing…" {
            SFSpeechRecognizer.requestAuthorization { _ in }
            Self.stopWord.start { [weak self] in self?.stopOnCommand() }
        }
        guard Self.escapes.isEmpty else { return }
        let escape: (NSEvent) -> Void = { [weak self] event in
            guard event.keyCode == 53 else { return }
            Task { @MainActor in
                if Date().timeIntervalSince(Self.lastEscape) < 0.6 { self?.stopOnCommand() }
                Self.lastEscape = Date()
            }
        }
        if let global = NSEvent.addGlobalMonitorForEvents(matching: .keyDown, handler: escape) { Self.escapes.append(global) }
        if let local = NSEvent.addLocalMonitorForEvents(matching: .keyDown, handler: { escape($0); return $0 }) { Self.escapes.append(local) }
        #endif
    }

    func stopOnCommand() {
        Overlay.clear()
        guard locked else { return }
        stop()
        respond("Stopped.", speak: false)
    }

    /// True when the request was handled here, without the model router.
    func handle(_ spoken: Spoken, _ prompt: String) -> Bool {
        switch spoken {
        case .stop:
            messages.append(Message(text: prompt, user: true))
            draft = ""
            if locked { stopOnCommand() } else { Overlay.clear(); respond("Nothing is running.", speak: false) }
        case .status:
            messages.append(Message(text: prompt, user: true))
            draft = ""
            let last = messages.last { !$0.user }?.text.prefix(200)
            respond(busy.isEmpty ? "Nothing right now." + (last.map { " The last thing I told you: “\($0)”" } ?? "")
                                 : "\(busy) Say “stop” to cancel.", speak: false, onScreenOnly: true)
        case .explain, .point:
            guard !locked else { return false }
            guard AXIsProcessTrusted() else { return false }
            messages.append(Message(text: prompt, user: true))
            draft = ""
            busy = "Looking…"
            let id = UUID()
            generation = id
            operation = Task {
                defer { if generation == id { busy = "" } }
                do { try await show(spoken) } catch {}
            }
        }
        return true
    }

    private func show(_ spoken: Spoken) async throws {
        let me = ProcessInfo.processInfo.processIdentifier
        if case .point(let name, let app) = spoken {
            let owners = (CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? [])
                .filter { ($0[kCGWindowLayer as String] as? Int) == 0 }
                .compactMap { $0[kCGWindowOwnerPID as String] as? pid_t }
            let pid = app.flatMap { wanted in NSWorkspace.shared.runningApplications.first { $0.localizedName?.caseInsensitiveCompare(wanted) == .orderedSame }?.processIdentifier }
                ?? (app == nil ? owners.first { $0 != me } : nil)
            guard let pid else { respond("I couldn’t find that app on screen.", speak: false, onScreenOnly: true); return }
            guard let thing = await Task.detached(operation: { ScreenThing.find(name, pid: pid) }).value else {
                respond("I couldn’t find “\(name)” there. Point your mouse at it and ask “what is this”.", speak: false, onScreenOnly: true); return
            }
            NSRunningApplication(processIdentifier: pid)?.activate()
            try await Task.sleep(for: .milliseconds(250))
            try await checkpoint()
            Overlay.point(thing.frame, title: thing.title, text: thing.facts)
            respond("It’s highlighted on your screen: \(thing.title). \(thing.facts)", speak: false, onScreenOnly: true)
            return
        }
        // typed into NOCA's own window: give a moment to move the pointer to the thing being asked about
        var found = ScreenThing.underMouse()
        if found == nil || NSApp.isActive && found?.app == NSRunningApplication.current.localizedName {
            busy = "Point your mouse at it…"
            try await Task.sleep(for: .seconds(3))
            found = ScreenThing.underMouse()
        }
        try await checkpoint()
        guard let thing = found else { respond("I can’t read what’s under your pointer.", speak: false, onScreenOnly: true); return }
        var text = thing.facts
        if thing.help.isEmpty && !thing.name.isEmpty {
            busy = "Explaining…"
            let question = "In one short sentence, what does the \(thing.role) called \(thing.title.prefix(60)) do in the Mac app \(thing.app)?"
            if let guess = try? await engine.request(["tool": "chat", "text": question])["text"] { text += " My guess: " + guess }
            try await checkpoint()
        }
        Overlay.point(thing.frame, title: thing.title, text: text)
        respond("\(thing.title). \(text)", speak: false, onScreenOnly: true)
    }
}
