import SwiftUI
import AppKit

/// First-launch walkthrough. Each permission step opens the exact System Settings pane.
struct Onboarding: View {
    @ObservedObject var session: Session
    @Binding var shown: Bool
    @State private var step = 0

    private struct Step { let icon: String; let title: String; let body: String; let button: String?; let url: String?; var panel = false }
    private let steps: [Step] = [
        Step(icon: "sparkles", title: "Welcome to NOCA Mac",
             body: "A voice-controlled assistant. The AI model and dictation run on this Mac, with no accounts or telemetry. Web searches and page visits go to the sites you use, like any browser. NOCA acts without asking (Auto mode is on; switch it off under Tools ▸ Permissions). Paying, sending, deleting and password fields are always left to you, and hidden folders like .ssh and Library are never opened on their own.", button: nil, url: nil),
        Step(icon: "lock.shield.fill", title: "Turn on permissions",
             body: "I’ll ask macOS for everything at once. Click Allow on each pop-up, then flip NOCA Mac on in the Settings page I open. NOCA restarts itself afterwards, and after that it won’t ask again. You can revisit this under Tools ▸ Permissions.", button: nil, url: nil, panel: true),
        Step(icon: "safari", title: "Safari (optional)",
             body: "To let NOCA read Safari pages: Safari ▸ Settings ▸ Advanced ▸ tick “Show features for web developers”, then Develop ▸ “Allow JavaScript from Apple Events”. Skip this to keep using the built-in browser.", button: "Open Safari",
             url: "file:///Applications/Safari.app"),
        Step(icon: "bell.badge.fill", title: "Notifications",
             body: "When a task needs you (a login, a consent screen), NOCA pauses and pings you. Enable banners under Tools ▸ “Notify me when a task needs attention”.", button: "Open Notification settings",
             url: "x-apple.systempreferences:com.apple.Notifications-Settings.extension"),
        Step(icon: "checkmark.seal.fill", title: "Try it",
             body: "Press ⌃⌥Space anywhere to open NOCA. Try: “What is my screen resolution?”, “Open Calculator”, or “Find me flights to Amsterdam”. The first answer takes a few seconds while the model loads. Use the button below to check that the model is running.", button: "Test the model", url: nil),
    ]

    var body: some View {
        let s = steps[step]
        VStack(spacing: 16) {
            Image(systemName: s.icon).font(.system(size: 40)).foregroundStyle(accent)
            Text(s.title).font(.title2.bold())
            Text(s.body).multilineTextAlignment(.center).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if s.panel { PermissionsPanel(auto: true).padding(.top, 4) }
            if let label = s.button {
                Button(label) {
                    if let address = s.url, let url = URL(string: address) { NSWorkspace.shared.open(url) }
                    else { Task { await session.checkModel() } }
                }.buttonStyle(.borderedProminent)
                if s.url == nil {
                    Text(session.performance.modelStatus).font(.caption).foregroundStyle(session.performance.modelOK == false ? .red : .secondary)
                }
            }
            Spacer(minLength: 0)
            HStack {
                Button("Skip") { finish() }
                Spacer()
                Text("\(step + 1) of \(steps.count)").font(.caption).foregroundStyle(.secondary)
                Spacer()
                if step > 0 { Button("Back") { step -= 1 } }
                Button(step == steps.count - 1 ? "Done" : "Next") { step == steps.count - 1 ? finish() : (step += 1) }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(28).frame(width: 560, height: s.panel ? 640 : 400)
    }

    private func finish() {
        UserDefaults.standard.set(true, forKey: "onboarded")
        shown = false
        if !UserDefaults.standard.bool(forKey: "toured") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { NotificationCenter.default.post(name: .init("showTour"), object: nil) }
        }
    }
}
