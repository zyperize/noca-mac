import AppKit
import SwiftUI
import UserNotifications

struct NeedsUser: LocalizedError, Identifiable {
    enum Target {
        case folder, browser, safari, automation, calendar, microphone, accessibility, files, screenRecording, contacts
        var button: String {
            switch self {
            case .folder: "Choose folder"
            case .browser: "Show page"
            case .safari: "Show Safari"
            default: "Open Settings"
            }
        }
        var pane: String? {
            switch self {
            case .automation: "Privacy_Automation"
            case .calendar: "Privacy_Calendars"
            case .microphone: "Privacy_Microphone"
            case .accessibility: "Privacy_Accessibility"
            case .files: "Privacy_FilesAndFolders"
            case .screenRecording: "Privacy_ScreenCapture"
            case .contacts: "Privacy_Contacts"
            default: nil
            }
        }
    }
    let id = UUID()
    let target: Target
    let reason: String
    var isConsent = false
    init(_ target: Target, _ reason: String) {
        self.target = target
        self.reason = reason
    }
    var errorDescription: String? { reason }
    static let calendar = NeedsUser(.calendar, "Allow Calendar access for NOCA Mac, then resume.")
    static let folder = NeedsUser(.folder, "Choose the folder I should use, then resume.")
    static let microphone = NeedsUser(.microphone, "Allow microphone access for NOCA Mac. Resume when you’re ready to record.")
    static func challenge(_ url: URL, text: String, safari: Bool) -> NeedsUser? {
        let host = url.host?.lowercased() ?? ""
        let first = text.prefix(800).lowercased()
        let login = ["accounts.google.com","login.microsoftonline.com","appleid.apple.com"].contains(host) ||
            url.path.range(of: #"(?i)/(sign-?in|log-?in|captcha|challenge)(/|$)"#, options: .regularExpression) != nil
        let verify = first.contains("verify you are human") || first.contains("unusual traffic") || first.contains("checking your browser") ||
            // Cloudflare's "are you human" page. NOCA never answers it: the person does.
            first.hasPrefix("just a moment") || first.contains("performing security verification")
        let consent = host == "consent.google.com" || first.contains("before you continue to google")
        guard login || verify || consent else { return nil }
        let task = consent ? "Review the consent options" : (verify ? "Complete the verification" : "Sign in directly")
        var r = NeedsUser(safari ? .safari : .browser, task + " on " + host + ", then resume. Keep passwords and codes in the browser.")
        r.isConsent = consent && !safari
        return r
    }
}

@MainActor enum Attention {
    static let key = "NOCAUserAction"
    static func ping() {
        NSApp.requestUserAttention(.informationalRequest)
        NSSound(named: "Glass")?.play()
        guard UserDefaults.standard.bool(forKey: "notify") else { return }
        let content = UNMutableNotificationContent()
        content.title = "NOCA Mac needs you"
        content.body = "Review the pending step in NOCA Mac to continue."
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: key, content: content, trigger: nil))
    }
    static func clear() {
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: [key])
        center.removeDeliveredNotifications(withIdentifiers: [key])
    }
}

@MainActor extension Session {
    func showPending() {
        guard let target = waiting?.target else { return }
        if let pane = target.pane {
            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?" + pane)!)
        } else if target == .folder {
            files.chooseFolder()
        } else if target == .browser {
            page = "Browser"
            NSApp.activate(ignoringOtherApps: true)
        } else if let app = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.Safari").first {
            app.activate()
        }
    }

    func resolve(_ retry: Bool) {
        let callback = continuation
        continuation = nil
        waiting = nil
        Attention.clear()
        callback?.resume(returning: retry)
    }

    func waitForUser(_ reason: NeedsUser) async throws {
        try Task.checkCancellation()
        // Cookie banners: pick the most private choice ("Reject all") unless the user asked to be asked.
        if reason.isConsent, !UserDefaults.standard.bool(forKey: "askCookies"), consentTries < 2,
           (try? await browser.rejectConsent()) == true {
            consentTries += 1
            try await Task.sleep(for: .seconds(2))
            return
        }
        consentTries = 0
        busy = "Waiting for you"
        paused = false
        waiting = reason
        record("Waiting for confirmation", since: .now)
        Attention.ping()
        // Settings panes open for you; pages and Safari only get a Dock bounce unless you chose to be interrupted.
        if reason.target.pane != nil || (focusSteal && reason.target != .folder) { showPending() }
        let retry = await withCheckedContinuation { continuation = $0 }
        guard retry else { throw CancellationError() }
        try Task.checkCancellation()
        busy = "Resuming…"
    }

    func runNativeStep(_ part: String, tool: String?) async throws -> String? {
        while true {
            try await checkpoint()
            do {
                return try await native(part, tool: tool)
            } catch let reason as NeedsUser {
                try await waitForUser(reason)
            } catch let error as CocoaError where error.code == .fileReadNoPermission {
                try await waitForUser(NeedsUser(.files, "Allow access to the selected folder, then resume."))
            }
        }
    }
}

struct PendingBar: View {
    @ObservedObject var session: Session
    var body: some View {
        if let reason = session.waiting {
            VStack(alignment: .leading, spacing: 8) {
                Label("Waiting for you", systemImage: "bell.badge.fill").foregroundStyle(.orange).font(.headline)
                Text(reason.reason).fixedSize(horizontal: false, vertical: true)
                HStack {
                    Button(reason.target.button) { session.showPending() }
                    Spacer()
                    Button("Stop") { session.stop() }
                    Button("Resume") { session.resolve(true) }.buttonStyle(.borderedProminent)
                }
            }.padding(14).background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 12)).overlay(RoundedRectangle(cornerRadius: 12).stroke(.orange)).padding(12)
        }
    }
}

struct NotificationSetting: View {
    @AppStorage("notify") var enabled = false
    @State var denied = false
    var body: some View {
        Toggle("Notify me when a task needs attention", isOn: Binding(get: { enabled }, set: { toggle in
            if !toggle { enabled = false; Attention.clear(); return }
            Task {
                enabled = (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert])) == true
                denied = !enabled
            }
        }))
        if denied { Text("To enable notifications, allow NOCA Mac in System Settings → Notifications.").font(.caption) }
    }
}
