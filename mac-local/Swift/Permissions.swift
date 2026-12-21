import SwiftUI
import AppKit
import AVFoundation
import Contacts
import EventKit
import ApplicationServices

/// One row per macOS permission: live status, a button that triggers the system prompt (then opens the right pane), and a Settings link.
struct PermissionsPanel: View {
    /// Onboarding sets this: ask for everything once, the first time the panel appears.
    var auto = false
    private static var openedPane = false
    private struct Perm: Identifiable {
        let id: String, icon: String, name: String, why: String, pane: String
        let granted: () -> Bool
        let request: () -> Void
    }

    /// System Events starts on demand; macOS answers "not found" (-600) for an app that isn't running, which used to read as "Off".
    static func startQuietly(_ bundle: String) {
        guard NSRunningApplication.runningApplications(withBundleIdentifier: bundle).isEmpty,
              let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundle) else { return }
        let cfg = NSWorkspace.OpenConfiguration(); cfg.activates = false; cfg.hides = true
        NSWorkspace.shared.openApplication(at: url, configuration: cfg) { _, _ in }
    }

    private static func automation(_ bundle: String, ask: Bool) -> OSStatus {
        if NSRunningApplication.runningApplications(withBundleIdentifier: bundle).isEmpty {
            if bundle == "com.apple.systemevents" { startQuietly(bundle) }   // only this one: the others would pop open on screen
            return -600
        }
        var addr = AEAddressDesc()
        let id = Array(bundle.utf8)
        guard AECreateDesc(DescType(typeApplicationBundleID), id, id.count, &addr) == noErr else { return -1 }
        defer { AEDisposeDesc(&addr) }
        return AEDeterminePermissionToAutomateTarget(&addr, typeWildCard, typeWildCard, ask)
    }

    private let perms: [Perm] = [
        Perm(id: "screen", icon: "camera.viewfinder", name: "Screen Recording", why: "Screenshots (“take a screenshot”).", pane: "Privacy_ScreenCapture",
             granted: { CGPreflightScreenCaptureAccess() }, request: { _ = CGRequestScreenCaptureAccess() }),
        Perm(id: "ax", icon: "hand.tap.fill", name: "Accessibility", why: "Close or minimise windows and press buttons in other apps.", pane: "Privacy_Accessibility",
             granted: { AXIsProcessTrusted() }, request: { _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary) }),
        Perm(id: "auto", icon: "gearshape.2.fill", name: "Automation (System Events)", why: "Volume, dark mode, windows. Notes, Messages and Safari ask the first time you use them.", pane: "Privacy_Automation",
             granted: { PermissionsPanel.automation("com.apple.systemevents", ask: false) == noErr },
             request: { PermissionsPanel.startQuietly("com.apple.systemevents"); DispatchQueue.global().asyncAfter(deadline: .now() + 1.2) { _ = PermissionsPanel.automation("com.apple.systemevents", ask: true) } }),
        Perm(id: "contacts", icon: "person.crop.circle", name: "Contacts", why: "Find who to text.", pane: "Privacy_Contacts",
             granted: { CNContactStore.authorizationStatus(for: .contacts) == .authorized },
             request: { CNContactStore().requestAccess(for: .contacts) { _, _ in } }),
        Perm(id: "calendar", icon: "calendar", name: "Calendar", why: "Read today’s schedule.", pane: "Privacy_Calendars",
             granted: { EKEventStore.authorizationStatus(for: .event) == .fullAccess },
             request: { Task { _ = try? await EKEventStore().requestFullAccessToEvents() } }),
        Perm(id: "mic", icon: "mic.fill", name: "Microphone", why: "Dictation (⌘D).", pane: "Privacy_Microphone",
             granted: { AVCaptureDevice.authorizationStatus(for: .audio) == .authorized },
             request: { AVCaptureDevice.requestAccess(for: .audio) { _ in } }),
    ]
    @State private var status: [String: Bool] = [:]
    @State private var working = false
    private let tick = Timer.publish(every: 2, on: .main, in: .common).autoconnect()

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Button(working ? "Asking macOS…" : "Turn on everything") { Self.askAll(perms.map { ($0.granted, $0.request, $0.pane) }) { working = $0 } }
                    .buttonStyle(.borderedProminent).disabled(working)
                Text("Fires every request at once. Click Allow on each macOS pop-up; I’ll then open the Settings page for any that need a switch.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            ForEach(perms) { p in
                HStack(spacing: 10) {
                    Image(systemName: p.icon).frame(width: 22).foregroundStyle(.secondary)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(p.name).font(.headline)
                        Text(p.why).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 8)
                    if status[p.id] == true {
                        Label("On", systemImage: "checkmark.circle.fill").foregroundStyle(.green).font(.callout)
                    } else {
                        Button("Turn on") {
                            p.request()
                            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
                                refresh()
                                if status[p.id] != true { Self.open(p.pane) }
                            }
                        }.buttonStyle(.borderedProminent).controlSize(.small)
                    }
                    Button("Settings") { Self.open(p.pane) }.controlSize(.small)
                }
            }
            Divider()
            HStack {
                Text("Switched one on but it still says Off? macOS applies Screen Recording and Accessibility to apps that start afterwards.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 8)
                Button("Restart NOCA Mac") { Self.relaunch() }.controlSize(.small)
            }
        }
        .onAppear {
            refresh()
            if auto && !UserDefaults.standard.bool(forKey: "permsAsked") {
                UserDefaults.standard.set(true, forKey: "permsAsked")
                Self.askAll(perms.map { ($0.granted, $0.request, $0.pane) }) { working = $0 }
            }
        }
        .onReceive(tick) { _ in refresh() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            refresh()
            // macOS only applies Screen Recording / Accessibility to apps that start afterwards: restart on return from Settings so nobody has to.
            if Self.openedPane { Self.openedPane = false; DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { Self.relaunch() } }
        }
    }

    /// All requests at once (macOS queues the pop-ups), then the guided part: open the Settings page for the first permission that still needs a switch.
    static func askAll(_ perms: [(granted: () -> Bool, request: () -> Void, pane: String)], _ working: @escaping (Bool) -> Void) {
        working(true)
        for p in perms where !p.granted() { p.request() }
        // Pre-ask Automation for the apps NOCA drives, so their prompts come now instead of mid-task.
        for bundle in ["com.apple.finder", "com.apple.Safari", "com.apple.Notes", "com.apple.MobileSMS", "com.apple.TextEdit", "com.apple.mail"] {
            DispatchQueue.global().async { _ = automation(bundle, ask: true) }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 6) {
            working(false)
            if let next = perms.first(where: { !$0.granted() }) { open(next.pane) }
        }
    }

    private func refresh() { for p in perms { status[p.id] = p.granted() } }

    static func open(_ pane: String) {
        if pane == "Privacy_ScreenCapture" || pane == "Privacy_Accessibility" { openedPane = true }
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?" + pane) { NSWorkspace.shared.open(url) }
    }

    static func relaunch() {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = ["-c", "sleep 1; /usr/bin/open -n \"$0\"", Bundle.main.bundlePath]
        try? p.run()
        NSApp.terminate(nil)
    }
}
