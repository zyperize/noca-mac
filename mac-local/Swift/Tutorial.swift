import SwiftUI

/// "How to use NOCA": short pages, each example fills the message box so you can try it. Skippable, replay from Tools ▸ Help.
struct Tutorial: View {
    @ObservedObject var session: Session
    @Binding var shown: Bool
    @State private var page = 0

    private struct Page { let icon: String; let title: String; let body: String; let tries: [String] }
    private let pages: [Page] = [
        Page(icon: "text.bubble.fill", title: "Just say what you want",
             body: "Type or press ⌘D and talk. NOCA picks the right tool itself. It opens apps, answers questions and writes drafts.",
             tries: ["open calculator", "what's 17 times 23", "write me a haiku about rain"]),
        Page(icon: "macwindow", title: "Control your Mac",
             body: "Volume, dark mode, screenshots, windows and buttons. These run instantly, with no AI guessing.",
             tries: ["turn the volume up", "take a screenshot of my screen", "close all windows in Calculator", "click the Equals button in Calculator"]),
        Page(icon: "magnifyingglass", title: "Find and open things",
             body: "Web results show up as big cards. Pick one to open it. Sites, YouTube and Settings pages open in one go.",
             tries: ["best pizza in lisbon", "open youtube", "play despacito on youtube", "open bluetooth settings", "find files named resume"]),
        Page(icon: "message.fill", title: "Text people, make notes",
             body: "NOCA finds the contact and opens a Messages draft. It never sends: you read it and press Return. Notes are created for you.",
             tries: ["text Mom happy birthday", "make a note called groceries with milk, eggs and bread"]),
        Page(icon: "arrow.triangle.branch", title: "Chain steps",
             body: "Join requests with “and” or “then”. NOCA runs them one after another.",
             tries: ["open safari and go to apple.com", "open notes and make a note called ideas with call Sam"]),
        Page(icon: "hand.raised.fill", title: "You stay in control",
             body: "NOCA works in the background and only bounces its Dock icon when it needs you. Paying, sending, deleting and passwords always stop for you. Press Stop any time. Auto mode (Tools) removes the other confirmations.",
             tries: []),
        Page(icon: "keyboard", title: "Shortcuts",
             body: "⌃⌥Space opens NOCA from anywhere. ⌘D dictates. Replay this tour any time under Tools ▸ Help.",
             tries: []),
    ]

    var body: some View {
        let p = pages[page]
        VStack(spacing: 16) {
            Image(systemName: p.icon).font(.system(size: 42)).foregroundStyle(accent)
            Text(p.title).font(.title.weight(.semibold))
            Text(p.body).font(.title3).multilineTextAlignment(.center).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            VStack(spacing: 8) {
                ForEach(p.tries, id: \.self) { t in
                    Button {
                        session.draft = t
                        shown = false
                    } label: {
                        HStack { Text("“\(t)”").font(.body); Spacer(); Text("Try it").font(.callout).foregroundStyle(accent) }
                            .padding(.horizontal, 14).padding(.vertical, 10)
                            .background(.quaternary.opacity(0.6), in: RoundedRectangle(cornerRadius: 10))
                    }.buttonStyle(.plain)
                }
            }
            Spacer(minLength: 0)
            HStack {
                Button("Skip tour") { finish() }
                Spacer()
                Text("\(page + 1) of \(pages.count)").font(.caption).foregroundStyle(.secondary)
                Spacer()
                if page > 0 { Button("Back") { page -= 1 } }
                Button(page == pages.count - 1 ? "Done" : "Next") { page == pages.count - 1 ? finish() : (page += 1) }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(28).frame(width: 560, height: 520)
    }

    private func finish() {
        UserDefaults.standard.set(true, forKey: "toured")
        shown = false
    }
}
