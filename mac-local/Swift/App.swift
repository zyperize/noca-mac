import SwiftUI
import AVFoundation

/// The folder holding mac-local/. Recorded at build time so the app also works from /Applications.
let root: URL = {
    let beside = Bundle.main.bundleURL.deletingLastPathComponent()
    if let path = Bundle.main.object(forInfoDictionaryKey: "NOCAProjectRoot") as? String,
       FileManager.default.fileExists(atPath: path + "/mac-local/worker.py") { return URL(fileURLWithPath: path) }
    return beside
}()
/// Off by default: NOCA works in the background and never pulls apps or pages in front of what you are doing.
var focusSteal: Bool { UserDefaults.standard.bool(forKey: "stealFocus") }
/// Auto mode (on by default; Tools ▸ Auto mode): skips every approval prompt. Hard blocks (pay/send/delete labels, password fields) stay.
var autoMode: Bool { UserDefaults.standard.object(forKey: "autoMode") as? Bool ?? true }
let accent = Color(red: 0.06, green: 0.55, blue: 0.43)

actor Engine {
    private var worker: Process?
    private var reader: FileHandle?
    private var writer: FileHandle?

    func shutdown() {
        if let worker, worker.isRunning { worker.terminate() }
        worker = nil
        reader = nil
        writer = nil
    }
    var pid: Int32? { worker?.processIdentifier }
    var running: Bool { worker?.isRunning == true }

    func request(_ input: [String:String]) throws -> [String:String] {
        if worker?.isRunning != true {
            let process = Process(), stdin = Pipe(), stdout = Pipe()
            process.currentDirectoryURL = root
            process.executableURL = root.appendingPathComponent("mac-local/.venv/bin/python")
            process.arguments = ["-u", "mac-local/worker.py"]
            var env = ProcessInfo.processInfo.environment
            env["PATH"] = "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
            env["NOCA_MODEL"] = UserDefaults.standard.string(forKey: "modelID") ?? ""
            if UserDefaults.standard.object(forKey: "modelAdapter") as? Bool == false { env["NOCA_ADAPTER"] = "off" }
            process.environment = env
            process.standardInput = stdin
            process.standardOutput = stdout
            try process.run()
            worker = process
            writer = stdin.fileHandleForWriting
            reader = stdout.fileHandleForReading
        }
        try writer?.write(contentsOf: JSONEncoder().encode(input) + Data([10]))
        var result = Data()
        while result.last != 10 {
            guard let reader else { throw CocoaError(.fileReadUnknown) }
            try Task.checkCancellation()
            var event = pollfd(fd: reader.fileDescriptor, events: Int16(POLLIN), revents: 0)
            var waits = 0
            while poll(&event, 1, 100) == 0 {
                if Task.isCancelled { shutdown(); throw CancellationError() }
                waits += 1
                if waits >= 900 { shutdown(); throw URLError(.timedOut) }
            }
            guard event.revents & Int16(POLLIN) != 0 else {
                worker?.terminate()
                worker = nil
                throw URLError(.timedOut)
            }
            let chunk = reader.availableData
            guard !chunk.isEmpty else {
                throw CocoaError(.fileReadUnknown)
            }
            result.append(chunk)
        }
        return try JSONDecoder().decode([String:String].self, from: result)
    }
}

struct Message: Identifiable {
    let id = UUID()
    let text: String
    var user = false
    /// Quotes another app's window or an earlier reply: shown to the user, never returned by the local API.
    var onScreenOnly = false
}

@MainActor final class Session: ObservableObject {
    @Published var webHits = [WebHit]()
    @Published var choices = [Choice]() { didSet { if choices.isEmpty { question = "Pick one" } } }
    @Published var question = "Pick one"
    var consentTries = 0
    @Published var messages = [Message]()
    @Published var draft = ""
    @Published var busy = "" { didSet { if busy != oldValue { busyChanged() } } }
    @Published var recording = false
    @Published var spoken = false
    @Published var proposed: String?
    @Published var error: String?
    let engine = Engine()
    let files = FileTools()
    @Published var browser = WebTools()
    let performance = Performance()
    @Published var page: String? = "Assistant"
    @Published var useSafari = UserDefaults.standard.bool(forKey: "useSafari") { didSet { UserDefaults.standard.set(useSafari, forKey: "useSafari") } }
    @Published var proposedTrip: FlightRequest?
    @Published var currentTrip: FlightRequest?
    @Published var history: [Activity] = []
    @Published var paused = false
    var operation: Task<Void,Never>?
    var idle: Task<Void,Never>?
    @Published var waiting: NeedsUser?
    var continuation: CheckedContinuation<Bool,Never>?
    var generation = UUID()

    func resetBrowser() {
        guard !locked else { return }
        browser.webView.stopLoading()
        webHits = []
        if currentTrip?.safari == false { currentTrip = nil }
        Task { @MainActor in
            await WebTools.clearStoredData()
            browser = WebTools()
        }
    }
    func unload() {
        idle?.cancel()
        Task { await engine.shutdown(); performance.track(pid: nil) }
    }
    func stop() {
Overlay.clear()
        generation = UUID()
        operation?.cancel()
        resolve(false)
        timer?.cancel()
        if let recorder {
            recorder.stop()
            try? FileManager.default.removeItem(at: recorder.url)
            self.recorder = nil
            recording = false
        }
        speech.stopSpeaking(at: .immediate)
        busy = ""
        paused = false
        unload()
    }
    func checkpoint() async throws {
        while paused { try await Task.sleep(for: .milliseconds(120)) }
        try Task.checkCancellation()
    }
    let speech = AVSpeechSynthesizer()
    var recorder: AVAudioRecorder?
    var timer: Task<Void,Never>?
    var locked: Bool { recording || !busy.isEmpty }

    func send(_ prompt: String, tool: String? = nil) {
        guard !prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        if tool == nil, let spoken = Spoken.parse(prompt), handle(spoken, prompt) { return }
guard !locked else {
            // Never drop a message silently: say what is happening and keep the text so it can be sent again.
            if tool == nil && waiting == nil { respond("Still working on your last request (\(busy.isEmpty ? "recording" : busy)). Press Stop, then ask again.", speak: false) }
            return
        }
        if tool == "showWeb" { page = "Browser"; return }
        messages.append(Message(text: prompt, user: true))
        if tool == nil { draft = "" }
        if tool == nil, let ask = Ask.first(prompt) {
            question = ask.question
            choices = ask.choices
            respond(ask.question, speak: false)
            return
        }
        var input = ["text": tool == nil && Agent.parse(prompt) == nil ? (Intent.chain(prompt) ?? prompt) : prompt]
        input["tool"] = tool
        run(input)
    }

    func run(_ input: [String:String], audio: URL? = nil) {
        busy = audio == nil ? "Thinking…" : "Transcribing…"
        idle?.cancel()
        let id = UUID()
        generation = id
        operation = Task {
            let start = Date()
            var label = audio == nil ? "Mac command" : "Dictation"
            defer {
                if let audio { try? FileManager.default.removeItem(at: audio) }
                if generation == id {
                    busy = ""
                    paused = false
                    record(label, since: start)
                    idle = Task {
                        do { try await Task.sleep(for: .seconds(180)) } catch { return }
                        if !locked { unload() }
                    }
                }
            }
            do {
                if let prompt = input["text"] {
                    let parts = prompt.hasPrefix("Steps: ") ? String(prompt.dropFirst(7)).components(separatedBy: " → ") : [prompt]
                    guard parts.count <= 20 else { throw ActionError("Use at most 20 actions at a time.") }
                    for (n, part) in parts.enumerated() {
                        try await checkpoint()
                        let step = Date()
                        let key = part.lowercased()
                        if key.contains("safari") { label = "Safari" }
                        else if key.contains("flight") || key == "read fares" { label = "Flight search" }
                        else if key.hasPrefix("browser ") || key.hasPrefix("explore page ") { label = "Browser" }
                        else if key.contains("file") || key.contains("folder") { label = "Files" }
                        if parts.count > 1 { busy = "Step \(n+1) of \(parts.count)…" }
                        if let reply = try await runNativeStep(part, tool: input["tool"]) {
                            try await checkpoint()
                            respond(reply, onScreenOnly: Commands.readsScreen(part))
                            if parts.count > 1 { record("Step \(n+1)", since: step) }
                            if proposedTrip != nil || ["cancelled.", "save cancelled."].contains(reply.lowercased()) { return }
                            if n == parts.count - 1 { return }
                            if part.lowercased().hasPrefix("browser ") { try await browser.waitUntilReady() }
                        } else if parts.count > 1 {
                            // not a native command: let the router handle this step (skills, sites, etc.)
                            let reply = try await inferAction(part)
                            try await checkpoint()
                            respond(reply, onScreenOnly: Agent.parse(part) != nil)
                            if n == parts.count - 1 { return }
                        }
                    }
                    label = "Local model or NOCA"
                    if input["tool"] == nil {
                        let answer = try await inferAction(prompt)
                        try await checkpoint()
                        respond(answer, speak:true, onScreenOnly: Agent.parse(prompt) != nil)
                        return
                    }
                }
                guard !performance.highPressure else {
                    throw ActionError("Memory pressure is high. Try again after it falls.")
                }
                let output = try await engine.request(input)
                try await checkpoint()
                performance.track(pid: await engine.pid)
                if let problem = output["error"] { throw ActionError(problem) }
                if let text = output["draft"] {
                    if text.isEmpty { error = "No speech detected. Try again." }
                    else { draft += (draft.isEmpty ? "" : " ") + text }
                }
                if let text = output["text"] {
                    respond(text, speak: true)
                    if autoMode, let id = output["app"], let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) {
                        let cfg = NSWorkspace.OpenConfiguration(); cfg.activates = focusSteal
                        _ = try? await NSWorkspace.shared.openApplication(at: url, configuration: cfg)
                    } else { proposed = output["app"] }
                }
            } catch is CancellationError {} catch {
                if generation == id { respond(error.localizedDescription); label += " • failed" }
            }
        }
    }

    func microphone() {
        if recording, let recorder {
            timer?.cancel()
            recorder.stop()
            recording = false
            self.recorder = nil
            run(["audio":recorder.url.path], audio: recorder.url)
            return
        }
        guard !locked else { return }
        speech.stopSpeaking(at: .immediate)
        busy = "Preparing microphone…"
        operation = Task {
            defer { busy = "" }
            while !(await AVCaptureDevice.requestAccess(for: .audio)) {
                do { try await waitForUser(.microphone) } catch { return }
            }
            guard !Task.isCancelled else { return }
            let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".wav")
            do {
                let mic = try AVAudioRecorder(url: url, settings: [
                    AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 16000,
                    AVNumberOfChannelsKey: 1, AVLinearPCMBitDepthKey: 16])
                guard mic.record() else { throw CocoaError(.fileWriteUnknown) }
                recorder = mic
                recording = true
                timer = Task {
                    do { try await Task.sleep(for: .seconds(30)) } catch { return }
                    if recording { microphone() }
                }
            } catch {
                try? FileManager.default.removeItem(at: url)
                self.error = error.localizedDescription
            }
        }
    }

    func launch(_ command: String) {
        let path = root.appendingPathComponent("mac-local/launch/" + command + ".command")
        if !NSWorkspace.shared.open(path) { error = "Could not open " + path.path }
    }
}

struct Home: View {
    @AppStorage("brainURL") private var brainURL = ""
    @ObservedObject var session: Session
    @FocusState var typing: Bool
    var body: some View {
        VStack(spacing: 0) {
            if session.messages.isEmpty {
                Spacer()
                VStack(alignment: .leading, spacing: 0) {
                    Text("What can I help with?").font(.system(size: 28, weight: .semibold)).padding(.bottom, 14)
                    suggestion("Find flights", "airplane", nil)
                    Divider()
                    suggestion("Visible apps", "macwindow.on.rectangle", "windows")
                    Divider()
                    suggestion("Browser", "globe", "showWeb")
                }.frame(maxWidth: 420).padding(.horizontal, 24).disabled(session.locked)
                Spacer()
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 20) {
                            ForEach(session.messages) { item in
                                Text(item.text).textSelection(.enabled).font(.body).lineSpacing(4)
                                    .padding(.horizontal, item.user ? 13 : 0).padding(.vertical, item.user ? 9 : 0)
                                    .background(item.user ? accent.opacity(0.13) : .clear, in: RoundedRectangle(cornerRadius: 12))
                                    .frame(maxWidth: .infinity, alignment: item.user ? .trailing : .leading).id(item.id)
                            }
                        }.padding(24)
                    }.onChange(of: session.messages.count) {
                        if let last = session.messages.last { proxy.scrollTo(last.id, anchor: .bottom) }
                    }
                }
            }
            if !session.busy.isEmpty && session.waiting == nil {
                HStack {
                    ProgressView().controlSize(.small)
                    Text(session.paused ? "Paused before next step" : session.busy)
                    Button(session.paused ? "Resume" : "Pause") { session.paused.toggle() }
                    Button("Stop") { session.stop() }.keyboardShortcut(.cancelAction)
                }.padding(8)
            }
            if !session.webHits.isEmpty && session.currentTrip == nil {
                HStack {
                    Text("Open result").foregroundStyle(.secondary)
                    ForEach(session.webHits.indices, id: \.self) { i in
                        Button(String(i+1)) { session.send("Open result " + String(i+1)) }
                            .help(session.webHits[i].title)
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
            VStack(alignment: .leading, spacing: 14) {
                TextField("Ask NOCA or dictate…", text: $session.draft, axis: .vertical)
                    .textFieldStyle(.plain).font(.system(size: 16)).lineLimit(1...7).focused($typing)
                    .onKeyPress(.return) { session.send(session.draft); return .handled }
                HStack {
                    Button { session.microphone() } label: {
                        Label(session.recording ? "Stop recording" : "Dictate", systemImage: session.recording ? "stop.circle.fill" : "mic.fill")
                    }.tint(session.recording ? .red : nil).disabled(!session.busy.isEmpty).keyboardShortcut("d")
                    if !session.draft.isEmpty {
                        Button {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(session.draft, forType: .string)
                        } label: { Label("Copy", systemImage: "doc.on.doc") }
                    }
                    Spacer()
                    Button { session.send(session.draft) } label: {
                        Image(systemName: "arrow.up.circle.fill").font(.system(size: 31))
                    }.buttonStyle(.plain).foregroundStyle(accent).disabled(session.locked || session.draft.isEmpty).help("Send")
                }
            }.padding(16).background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 14))
                .overlay(RoundedRectangle(cornerRadius: 14).stroke(.quaternary)).padding(.horizontal, 24)
            Text("\(UserDefaults.standard.string(forKey: "modelID").flatMap { $0.isEmpty ? nil : $0.split(separator: "/").last.map(String.init) } ?? "Qwen3 1.7B") on this Mac. \(Agent.destination(brainURL).map { "Screen tasks go to \($0) first. " } ?? "")Web requests go online.")
                .font(.caption).foregroundStyle(.secondary).padding(14)
        }.onAppear { typing = true }
    }
    func suggestion(_ title: String, _ symbol: String, _ tool: String?) -> some View {
        Button { session.send(title, tool: tool) } label: {
            Label(title, systemImage: symbol).frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 10).contentShape(Rectangle())
        }.buttonStyle(.plain)
    }
}

struct Tools: View {
    @ObservedObject var session: Session
    @State var pending: String?
    var body: some View {
        Form {
            Section("Help") {
                Button("Show welcome walkthrough") { NotificationCenter.default.post(name: .init("showWelcome"), object: nil) }
                Button("Replay the how-to tour") { NotificationCenter.default.post(name: .init("showTour"), object: nil) }
            }
            Section("AI model") { ModelSettings() }
            Section("Permissions") { PermissionsPanel(); AutoModeSetting() }
            Section("For other apps") { RemoteSetting(session: session) }
            Section("Attention") { NotificationSetting() }
            Section("NOCA command line") {
                row("Interactive console", "terminal", "tui")
                row("Computer, browser and terminal actions", "keyboard", "actions")
                row("Virtual machines", "desktopcomputer", "vm list")
                row("Sandboxes", "shippingbox", "sandbox list")
                row("Tasks", "checklist", "task --help")
                row("MCP servers", "network", "mcp list")
                row("All commands", "book", "--help")
            }
            Section {
                ForEach(["gateway","router","guardrail"], id: \.self) { name in
                    HStack {
                        Text(name.capitalized)
                        Spacer()
                        Button("Status") { session.launch(name + " status") }
                        Button("Start") { pending = name }
                    }
                }
            } header: { Text("Services") } footer: {
                Text("Commands open in Terminal. Services require upstream setup and may download components. The local assistant runs independently.")
            }
            Section("Workspace") {
                Button("Show NOCA in Finder") { NSWorkspace.shared.open(root) }
                Button("Open setup guide") { NSWorkspace.shared.open(root.appendingPathComponent("mac-local/README.md")) }
            }
        }.formStyle(.grouped)
        .alert("Start NOCA " + (pending ?? "") + "?", isPresented: .init(get: { pending != nil }, set: { if !$0 { pending = nil } })) {
            Button("Cancel", role: .cancel) {}
            Button("Start") { if let pending { session.launch(pending + " start") } }
        } message: { Text("This runs a separate service which may remain active after closing the app.") }
    }
    func row(_ name: String, _ icon: String, _ command: String) -> some View {
        HStack {
            Label(name, systemImage: icon)
            Spacer()
            Button("Open ↗") { session.launch(command) }
        }
    }
}

#if !TESTING
@main struct NocaMac: App {
    @StateObject var session = Session()
    @Environment(\.openWindow) var openWindow
    @State var showWelcome = !UserDefaults.standard.bool(forKey: "onboarded")
    @State var showTour = false
    var body: some Scene {
        Window("NOCA Mac", id: "main") {
            NavigationSplitView {
                List(selection: $session.page) {
                    Label("Assistant", systemImage: "waveform").tag("Assistant")
                    Label("Browser", systemImage: "globe").tag("Browser")
                    Label("Files", systemImage: "folder").tag("Files")
                    Section("Workspace") {
                        Label("Commands", systemImage: "command").tag("Commands")
                        Label("Activity", systemImage: "waveform.path.ecg").tag("Activity")
                    }
                    Label("Tools", systemImage: "square.grid.2x2").tag("Tools")
                }.navigationSplitViewColumnWidth(min: 155, ideal: 190)
                .safeAreaInset(edge: .bottom) {
                    ModelBadge(performance: session.performance) { Task { await session.checkModel() } }
                }
            } detail: {
                Group {
                    if session.page == "Files" { FilesPanel(files: session.files).padding(18) }
                    else if session.page == "Browser" { WebWorkspace(session: session) }
                    else if session.page == "Commands" { ActionList(session: session) }
                    else if session.page == "Activity" { ActivityPanel(session: session) }
                    else if session.page == "Tools" { Tools(session: session) }
                    else { Home(session: session) }
                }.navigationTitle(session.page ?? "Assistant")
                .toolbar {
                    Toggle(isOn: $session.spoken) {
                        Label("Speak replies", systemImage: session.spoken ? "speaker.wave.2.fill" : "speaker.slash")
                    }.help("Speak replies").toggleStyle(.button)
                    Button { session.messages.removeAll(); session.webHits = []; session.draft = ""; session.currentTrip = nil; session.page = "Assistant" } label: {
                        Label("Clear session", systemImage: "square.and.pencil")
                    }.disabled(session.locked).keyboardShortcut("n")
                }
            }.frame(minWidth: 790, minHeight: 510).tint(accent)
            .safeAreaInset(edge: .top) { PendingBar(session: session) }
            .onAppear {
                session.performance.register {
                    openWindow(id: "main")
                    session.page = "Assistant"
                    NSApp.activate(ignoringOtherApps: true)
                    NSApp.windows.first(where: { $0.canBecomeMain })?.makeKeyAndOrderFront(nil)
                }
            }
            .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didActivateApplicationNotification)) { note in
                if let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                   app.processIdentifier != getpid(), app.activationPolicy == .regular { MacTools.target = app }
            }
            .onAppear { RemoteServer.shared.apply(session) }
            .onReceive(NotificationCenter.default.publisher(for: .init("showWelcome"))) { _ in showWelcome = true }
            .onReceive(NotificationCenter.default.publisher(for: .init("showTour"))) { _ in showTour = true }
            .sheet(isPresented: $showTour) { Tutorial(session: session, shown: $showTour) }
            .onReceive(NotificationCenter.default.publisher(for: .init("modelChanged"))) { _ in
                Task { await session.engine.shutdown(); await session.checkModel() }
            }
            .onReceive(session.performance.$highPressure) { high in
                if high && !session.locked { session.unload() }
            }
            .sheet(isPresented: Binding(get: { !session.choices.isEmpty }, set: { if !$0 { session.choices = [] } })) { ChoiceCards(session: session) }
            .sheet(isPresented: $showWelcome) { Onboarding(session: session, shown: $showWelcome) }
            .sheet(item: $session.proposedTrip) { trip in
                FlightForm(trip: trip) { session.startTrip($0) }
            }
            .alert("Open application?", isPresented: .init(get: { session.proposed != nil }, set: { if !$0 { session.proposed = nil } })) {
                Button("Cancel", role: .cancel) {}
                Button("Open") {
                    if let id = session.proposed, let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) {
                        NSWorkspace.shared.open(url)
                    } else { session.error = "Application unavailable." }
                }
            } message: { Text(session.messages.last?.text ?? "") }
            .alert("NOCA Mac", isPresented: .init(get: { session.error != nil }, set: { if !$0 { session.error = nil } })) {
                Button("OK") {}
            } message: { Text(session.error ?? "") }
        }.defaultSize(width: 940, height: 630)
    }
}
#endif


struct ModelBadge: View {
    @ObservedObject var performance: Performance
    var check: () -> Void
    var body: some View {
        let ok = performance.modelOK
        Button(action: check) {
            Label(ok == true ? "Model running" : ok == false ? "Model FAILED" : "Local model · tap to test",
                  systemImage: ok == true ? "checkmark.circle.fill" : ok == false ? "xmark.octagon.fill" : "cpu")
                .foregroundStyle(ok == true ? Color.green : ok == false ? Color.red : Color.secondary)
                .font(.caption)
        }.buttonStyle(.plain).padding().help(performance.modelStatus)
    }
}
