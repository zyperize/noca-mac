import SwiftUI
import AppKit

/// One thing to try on the empty screen: what you would say, and what kind of thing it is.
struct Starter: Identifiable {
    let say: String, kind: String, symbol: String
    var tool: String? = nil
    var id: String { say }
    static let all = [
        Starter(say: "Set a timer for 10 minutes", kind: "Mac", symbol: "timer"),
        Starter(say: "Snap this window to the left", kind: "Windows", symbol: "rectangle.lefthalf.filled"),
        Starter(say: "What is an 18% tip on 64?", kind: "Exact math", symbol: "percent"),
        Starter(say: "Find flights", kind: "Web", symbol: "airplane"),
        Starter(say: "Summarize this window", kind: "Screen", symbol: "text.viewfinder"),
    ]
}

func seconds(_ took: TimeInterval) -> String {
    took < 0.1 ? "Instant" : String(format: "%.1f s", took)
}

struct MessageRow: View {
    let item: Message
    var body: some View {
        if item.user {
            Text(item.text).textSelection(.enabled).font(.system(size: 14))
                .padding(.horizontal, 14).padding(.vertical, 9)
                .background(Color.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 17, style: .continuous))
                .frame(maxWidth: .infinity, alignment: .trailing).padding(.leading, 80)
        } else {
            VStack(alignment: .leading, spacing: 5) {
                Text(item.text).textSelection(.enabled).font(.system(size: 14)).lineSpacing(4)
                if let took = item.took { Text(seconds(took)).font(.system(size: 11)).foregroundStyle(.tertiary) }
            }.frame(maxWidth: .infinity, alignment: .leading).padding(.trailing, 40)
        }
    }
}

/// Mic, text and send in one field. Shared by the main window and the quick bar.
struct Composer: View {
    @ObservedObject var session: Session
    var large = false
    @FocusState private var typing: Bool
    var body: some View {
        HStack(alignment: .bottom, spacing: 10) {
            Button { session.microphone() } label: {
                Image(systemName: session.recording ? "stop.circle.fill" : "mic")
                    .font(.system(size: large ? 19 : 17)).frame(width: 30, height: 30).contentShape(Rectangle())
            }
            .buttonStyle(.plain).foregroundStyle(session.recording ? Color.red : Color.secondary)
            .disabled(!session.busy.isEmpty).keyboardShortcut("d")
            .help(session.recording ? "Stop recording" : "Dictate (⌘D)")
            .accessibilityLabel(session.recording ? "Stop recording" : "Dictate")
            TextField(session.recording ? "Listening…" : "Ask NOCA or say it", text: $session.draft, axis: .vertical)
                .textFieldStyle(.plain).font(.system(size: large ? 19 : 15)).lineLimit(1...6).focused($typing)
                .padding(.vertical, large ? 3 : 6)
                .onKeyPress(.return) { session.send(session.draft); return .handled }
            if !session.busy.isEmpty {
                Button { session.stop() } label: { Image(systemName: "stop.circle.fill").font(.system(size: 27)) }
                    .buttonStyle(.plain).foregroundStyle(.secondary).keyboardShortcut(.cancelAction).help("Stop")
                    .accessibilityLabel("Stop")
            } else {
                Button { session.send(session.draft) } label: { Image(systemName: "arrow.up.circle.fill").font(.system(size: 27)) }
                    .buttonStyle(.plain).foregroundStyle(session.draft.isEmpty ? Color.secondary.opacity(0.4) : accent)
                    .disabled(session.locked || session.draft.isEmpty).help("Send").accessibilityLabel("Send")
            }
        }
        .onAppear { typing = true }
    }
}

/// What NOCA is doing right now, with the way to pause it.
struct Working: View {
    @ObservedObject var session: Session
    var body: some View {
        HStack(spacing: 9) {
            ProgressView().controlSize(.small)
            Text(session.paused ? "Paused before the next step" : session.busy).font(.system(size: 13)).foregroundStyle(.secondary)
            Button(session.paused ? "Resume" : "Pause") { session.paused.toggle() }.buttonStyle(.plain).foregroundStyle(accent).font(.system(size: 13))
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct Home: View {
    @AppStorage("brainURL") private var brainURL = ""
    @ObservedObject var session: Session
    private let column: CGFloat = 640

    var body: some View {
        VStack(spacing: 0) {
            if session.messages.isEmpty { welcome } else { conversation }
            if !session.webHits.isEmpty && session.currentTrip == nil {
                HStack {
                    Text("Open result").foregroundStyle(.secondary)
                    ForEach(session.webHits.indices, id: \.self) { i in
                        Button(String(i+1)) { session.send("Open result " + String(i+1)) }.help(session.webHits[i].title)
                    }
                    Button("Dismiss") { session.webHits.removeAll() }
                }.disabled(session.locked).padding(.bottom, 8)
            }
            if session.currentTrip != nil {
                HStack {
                    Button("Read fares") { session.send("Read fares") }
                    Button("Save last reply") { session.send("Save last reply") }
                    Button("Finish trip") { session.currentTrip = nil }
                }.disabled(session.locked).padding(.bottom, 8)
            }
            Composer(session: session)
                .padding(.horizontal, 12).padding(.vertical, 9)
                .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).stroke(Color.primary.opacity(0.1)))
                .shadow(color: .black.opacity(0.07), radius: 10, y: 3)
                .frame(maxWidth: column).padding(.horizontal, 24)
            Text("\(modelName) on this Mac. \(Agent.destination(brainURL).map { "Screen tasks go to \($0) first. " } ?? "")Web requests go online.")
                .font(.system(size: 11)).foregroundStyle(.tertiary).padding(.top, 10).padding(.bottom, 12)
        }
    }

    private var modelName: String {
        UserDefaults.standard.string(forKey: "modelID").flatMap { $0.isEmpty ? nil : $0.split(separator: "/").last.map(String.init) } ?? "Qwen3 1.7B"
    }

    private var welcome: some View {
        VStack(alignment: .leading, spacing: 0) {
            Spacer(minLength: 16)
            Text("What can I do for you?").font(.system(size: 30, weight: .semibold)).tracking(-0.4)
            Text("Press ⌃⌥Space from any app.").font(.system(size: 14)).foregroundStyle(.secondary).padding(.top, 6).padding(.bottom, 22)
            VStack(spacing: 0) {
                ForEach(Starter.all) { s in
                    Button { session.send(s.say, tool: s.tool) } label: {
                        HStack(spacing: 12) {
                            Image(systemName: s.symbol).font(.system(size: 15)).foregroundStyle(.secondary).frame(width: 22)
                            Text(s.say).font(.system(size: 14))
                            Spacer()
                            Text(s.kind).font(.system(size: 12)).foregroundStyle(.tertiary)
                        }.padding(.horizontal, 14).padding(.vertical, 11).contentShape(Rectangle())
                    }.buttonStyle(.plain)
                    if s.id != Starter.all.last?.id { Divider().padding(.leading, 48) }
                }
            }
            .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .disabled(session.locked)
            Spacer(minLength: 16)
        }.frame(maxWidth: column).padding(.horizontal, 24).frame(maxHeight: .infinity)
    }

    private var conversation: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 18) {
                    ForEach(session.messages) { MessageRow(item: $0).id($0.id) }
                    if !session.busy.isEmpty && session.waiting == nil { Working(session: session) }
                }.frame(maxWidth: column).padding(24).frame(maxWidth: .infinity)
            }
            .defaultScrollAnchor(.bottom)
            .onChange(of: session.messages.count) {
                if let last = session.messages.last { proxy.scrollTo(last.id, anchor: .bottom) }
            }
        }
    }
}

/// The floating bar behind ⌃⌥Space: ask from any app without leaving it.
struct QuickBar: View {
    @ObservedObject var session: Session
    var open: () -> Void = {}
    var close: () -> Void = {}
    /// Only the exchange that started here, so opening the bar never shows an old reply over someone's shoulder.
    let since: Int

    private var reply: Message? { session.messages.dropFirst(since).last { !$0.user } }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Composer(session: session, large: true)
            if !session.busy.isEmpty { Divider(); Working(session: session) }
            else if let reply {
                Divider()
                ScrollView { MessageRow(item: reply).padding(.vertical, 2) }.frame(maxHeight: 180).fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Text("Esc to close").font(.system(size: 11)).foregroundStyle(.tertiary)
                Spacer()
                Button("Open NOCA", action: open).buttonStyle(.plain).foregroundStyle(accent).font(.system(size: 11, weight: .medium))
            }
        }
        .padding(14).frame(width: 600)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).stroke(Color.primary.opacity(0.12)))
        .onExitCommand(perform: close)
        .tint(accent)
    }
}

@MainActor final class QuickPanel: NSPanel {
    static let shared = QuickPanel()
    private init() {
        super.init(contentRect: NSRect(x: 0, y: 0, width: 600, height: 110), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isFloatingPanel = true
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        backgroundColor = .clear
        isOpaque = false
        hasShadow = true
        hidesOnDeactivate = false
        isMovableByWindowBackground = true
    }
    override var canBecomeKey: Bool { true }

    func toggle(_ session: Session, open: @escaping () -> Void) {
        if isVisible { orderOut(nil); contentViewController = nil; return }
        let bar = QuickBar(session: session, open: { [weak self] in self?.orderOut(nil); open() },
                           close: { [weak self] in self?.orderOut(nil); self?.contentViewController = nil }, since: session.messages.count)
        let host = NSHostingController(rootView: bar)
        host.sizingOptions = .preferredContentSize
        contentViewController = host
        if let screen = NSScreen.main {
            let v = screen.visibleFrame
            setFrameTopLeftPoint(NSPoint(x: v.midX - 300, y: v.maxY - v.height * 0.22))
        }
        makeKeyAndOrderFront(nil)
    }
}
