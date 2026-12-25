import SwiftUI

/// Settings ▸ AI model. Empty id = the bundled, router-tuned Qwen3-1.7B. Anything else is a
/// Hugging Face MLX repo id (e.g. mlx-community/Qwen3-4B-4bit) or a local model folder.
struct ModelSettings: View {
    @AppStorage("modelID") private var modelID = ""
    @AppStorage("modelAdapter") private var adapter = true
    @State private var field = ""
    @State private var status = ""
    @State private var working = false
    private var custom: Bool { !modelID.isEmpty }

    @State private var mine = false

    var body: some View {
        Group {
            Picker("Model", selection: $mine) {
                Text("Trained Qwen3 1.7B (recommended)").tag(false)
                Text("My own model").tag(true)
            }.pickerStyle(.radioGroup).onChange(of: mine) { _, now in
                if !now && custom { modelID = ""; field = ""; changed() }
            }
            if !mine {
                Toggle("Use the trained router", isOn: $adapter).onChange(of: adapter) { _, _ in changed() }
                Text("A small classifier trained to pick the right tool. Turn off to ask the plain 1.7B instead.").font(.caption).foregroundStyle(.secondary)
            } else {
                TextField("Hugging Face MLX repo or folder", text: $field, prompt: Text("mlx-community/Qwen3-4B-4bit"))
                    .onSubmit(apply)
                HStack {
                    Button(working ? "Working…" : "Download & use") { apply() }.disabled(working || field.trimmingCharacters(in: .whitespaces).isEmpty)
                    Button("Choose folder…") {
                        let panel = NSOpenPanel()
                        panel.canChooseDirectories = true; panel.canChooseFiles = false
                        if panel.runModal() == .OK, let url = panel.url { field = url.path }
                    }.disabled(working)
                }
                Text("Custom models run without the trained router, so tool routing may be less accurate. Keep it near 2 GB or less on an 8 GB Mac. Nothing is downloaded until you press the button.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if !status.isEmpty { Text(status).font(.caption).textSelection(.enabled) }
        }.onAppear { field = modelID; mine = custom }
    }

    func changed() { NotificationCenter.default.post(name: .init("modelChanged"), object: nil) }

    /// Downloads and health-checks in a throwaway process; the choice is saved only if it generates.
    func apply() {
        let id = field.trimmingCharacters(in: .whitespaces)
        guard !id.isEmpty, !working else { return }
        working = true; status = "Downloading and testing \(id)…"
        Task.detached {
            let process = Process(), pipe = Pipe()
            process.currentDirectoryURL = root
            process.executableURL = root.appendingPathComponent("mac-local/.venv/bin/python")
            process.arguments = ["-u", "mac-local/assistant.py", "--download"]
            var env = ProcessInfo.processInfo.environment
            env["NOCA_MODEL"] = id
            process.environment = env
            process.standardOutput = pipe; process.standardError = pipe
            let line: String
            if (try? process.run()) == nil { line = "Could not start the model test." } else {
                let out = pipe.fileHandleForReading.readDataToEndOfFile()
                process.waitUntilExit()
                let text = String(decoding: out, as: UTF8.self).split(separator: "\n").last.map(String.init) ?? ""
                line = process.terminationStatus == 0 ? text : "FAIL · " + String(text.suffix(200))
            }
            await MainActor.run {
                working = false; status = line
                if line.hasPrefix("OK") { modelID = id; changed() }
            }
        }
    }
}

/// Tools ▸ Auto mode. Off by default; turning it on shows a warning first.
struct AutoModeSetting: View {
    @AppStorage("autoMode") private var on = true
    @AppStorage("askCookies") private var askCookies = false
    @AppStorage("stealFocus") private var stealFocus = false
    var body: some View {
        TextField("Bigger model for screen tasks (web address, optional)", text: Binding(
            get: { UserDefaults.standard.string(forKey: "brainURL") ?? "" }, set: { UserDefaults.standard.set($0.trimmingCharacters(in: .whitespaces), forKey: "brainURL") }))
        Text("When set, the text of the window you ask about is sent to that machine. Leave empty to keep everything on this Mac.").font(.caption).foregroundStyle(.secondary)
        Toggle("Bring apps and pages to the front while working", isOn: $stealFocus)
        Text("Off (recommended): NOCA works in the background, with its own browser, and only bounces its Dock icon when it needs you. To park NOCA on its own desktop, right-click its Dock icon ▸ Options ▸ Assign To ▸ This Desktop.")
            .font(.caption).foregroundStyle(.secondary)
        Toggle("Ask me before answering cookie banners", isOn: $askCookies)
        Text("Off: NOCA clicks “Reject all” (the most private choice) on Google’s cookie page in its own browser.")
            .font(.caption).foregroundStyle(.secondary)
        Toggle("Auto mode: never ask for approval", isOn: Binding(get: { on }, set: { want in
            guard want else { on = false; return }
            let alert = NSAlert()
            alert.alertStyle = .critical
            alert.messageText = "Turn on Auto mode?"
            alert.informativeText = "NOCA will open apps, create notes and documents, click and fill web pages, move files and search your whole home folder without asking. A wrong guess from a small model happens, and it can change or move your files and drafts. Payments, sending, deleting accounts and password fields stay blocked. Only turn this on if you accept that."
            alert.addButton(withTitle: "Turn on Auto mode")
            alert.addButton(withTitle: "Cancel")
            on = alert.runModal() == .alertFirstButtonReturn
        }))
        Text("On by default. Skips every confirmation prompt and lets file tools reach your home folder (never hidden folders or Library). macOS privacy prompts (Microphone, Automation, Accessibility) still come from the system.")
            .font(.caption).foregroundStyle(.secondary)
    }
}

struct Choice: Identifiable {
    let id = UUID()
    let title: String, detail: String, summary: String, command: String
}

/// The think-first step: a request too vague to act on gets one question as cards.
/// Written by hand on purpose: the 1.7B model repeats itself when asked to invent options.
struct Ask {
    let question: String, choices: [Choice]

    static func first(_ text: String) -> Ask? {
        let q = text.trimmingCharacters(in: CharacterSet(charactersIn: " .!?\n"))
        func match(_ pattern: String) -> String? {
            guard let re = try? NSRegularExpression(pattern: "^(?:(?:hey|ok|okay|yo|bro|pls|please|can you|can u|could you)[, ]+)*(?:" + pattern + ")(?: pls| please| for me)?$", options: .caseInsensitive),
                  let m = re.firstMatch(in: q, range: NSRange(q.startIndex..., in: q)) else { return nil }
            return m.numberOfRanges > 1 ? Range(m.range(at: 1), in: q).map { String(q[$0]) } ?? "" : ""
        }
        func card(_ title: String, _ detail: String, _ command: String) -> Choice {
            Choice(title: title, detail: detail, summary: "Runs: \(command)", command: command)
        }
        if match("(?:order|get)(?: me)?(?: some| a)? (?:food|something(?: to eat)?|dinner|lunch|breakfast|takeout)") != nil {
            return Ask(question: "What are you in the mood for?", choices: ["Pizza", "Sushi", "Burgers", "Thai food"].map { card($0, "Find delivery", "order \($0.lowercased())") })
        }
        if let place = match("(?:plan|help me plan)(?: me)?(?: a| my| our)? (?:trip|vacation|holiday) to ([\\w ]{2,40})") {
            return Ask(question: "What should I look up first for \(place)?", choices: [
                card("Flights", "Prices and times", "browser search flights to \(place)"),
                card("Places to stay", "Hotels and areas", "browser search best places to stay in \(place)"),
                card("Things to do", "What is worth seeing", "browser search things to do in \(place)")])
        }
        if match("(?:play|put on)(?: me)?(?: some)? (?:music|something|a song)") != nil {
            return Ask(question: "What do you want to hear?", choices: ["Lofi", "Hip hop", "Pop hits", "Rock"].map { card($0, "On YouTube", "play \($0.lowercased()) on youtube") })
        }
        if match("make(?: me)? something(?: cool| fun)?") != nil {
            return Ask(question: "What kind of thing?", choices: [
                card("A beat", "MIDI file you can open", "make a trap beat"),
                card("A story", "Written here", "chat: write a very short original story"),
                card("Ideas", "A list to pick from", "chat: give me five fun project ideas")])
        }
        if let name = match("watch (?!(?:a|an|the|my|this|that|it|some|something)\\b)([\\w' ]{2,30}?)"),
           match(".*\\b(?:stream|live|video|videos|movie|trailer|episode|youtube|yt|twitch|kick)\\b.*") == nil {
            return Ask(question: "Where do you want to watch \(name)?", choices: [
                card("Live on Twitch", "Their channel", "watch \(name) on twitch"),
                card("Live on Kick", "Their channel", "watch \(name) on kick"),
                card("YouTube videos", "Search results", "play \(name) on youtube")])
        }
        return nil
    }
}

/// Pop-up cards for "pick one": big text, one short summary each.
struct ChoiceCards: View {
    @ObservedObject var session: Session
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(session.question).font(.largeTitle.bold())
            ScrollView {
                VStack(spacing: 14) {
                    ForEach(session.choices) { c in
                        Button {
                            session.choices = []
                            session.send(c.command)
                        } label: {
                            VStack(alignment: .leading, spacing: 6) {
                                Text(c.title).font(.title2.bold()).multilineTextAlignment(.leading)
                                if !c.detail.isEmpty { Text(c.detail).font(.headline).foregroundStyle(.secondary) }
                                Text(c.summary).font(.title3).multilineTextAlignment(.leading).lineLimit(5)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading).padding(18)
                            .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 16))
                        }.buttonStyle(.plain)
                    }
                }
            }
            HStack { Spacer(); Button("Cancel") { session.choices = [] }.keyboardShortcut(.cancelAction).controlSize(.large) }
        }.padding(24).frame(width: 620, height: 640)
    }
}
