import SwiftUI
import AppKit
import AVFoundation
import Contacts
import EventKit
import ApplicationServices

/// One row per macOS permission: live status, a button that triggers the system prompt (then opens the right pane), and a Settings link.
struct PermissionsPanel: View {
    private struct Perm: Identifiable {
        let id: String, icon: String, name: String, why: String, pane: String
        let granted: () -> Bool
        let request: () -> Void
    }

    private static func automation(_ bundle: String, ask: Bool) -> OSStatus {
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
             request: { _ = PermissionsPanel.automation("com.apple.systemevents", ask: true) }),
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
    private let tick = Timer.publish(every: 2, on: .main, in: .common).autoconnect()

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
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
        .onAppear(perform: refresh)
        .onReceive(tick) { _ in refresh() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in refresh() }
    }

    private func refresh() { for p in perms { status[p.id] = p.granted() } }

    static func open(_ pane: String) {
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
