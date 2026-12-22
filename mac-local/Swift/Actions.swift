import AVFoundation
import SwiftUI

struct Activity: Identifiable {
    let id = UUID()
    let time = Date()
    let label: String
    let seconds: Double
}

enum Commands {
    /// Native commands whose reply is text from another app's window.
    static func readsScreen(_ command: String) -> Bool {
        normalize(command).trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == "inspect app controls"
    }

    static func normalize(_ original: String) -> String {
        var line = original.trimmingCharacters(in: .whitespacesAndNewlines)
        for prefix in ["hey ", "can you ", "can u ", "could you ", "could u ", "would you ", "please ", "pls "] where line.lowercased().hasPrefix(prefix) {
            line = String(line.dropFirst(prefix.count))
        }
        let lower = line.lowercased()
        if ["list files", "show my files", "show files"].contains(lower) { return "list" }
        if ["my calendar today", "what's on my calendar today?", "show my calendar"].contains(lower) { return "calendar today" }
        if lower == "open safari" { return "open app Safari" }
        if lower.hasPrefix("open "), lower.hasSuffix(" in safari") {
            return "safari open " + String(line.dropFirst(5).dropLast(10))
        }
        if lower.hasPrefix("open "), !line.dropFirst(5).contains(" "), line.dropFirst(5).contains(".") {
            return "browser open " + String(line.dropFirst(5))
        }
        let aliases = [
            ("find files named ", "search | "), ("find files containing ", "search | "),
            ("find file ", "search | "), ("find files ", "search | "), ("search files for ", "search | "),
            ("read file ", "read | "), ("show in finder ", "reveal | "), ("reveal file ", "reveal | "),
            ("make a note ", "notes draft "), ("create a note ", "notes draft "),
            ("draft an email ", "mail draft "), ("draft a message ", "messages draft "),
            ("write in textedit ", "textedit document "), ("google for ", "browser search "),
            ("search the web for ", "browser search "), ("search for ", "browser search "), ("search google for ", "browser search "), ("google search ", "browser search "),
            ("launch ", "open app ")
        ]
        for (prefix, replacement) in aliases where lower.hasPrefix(prefix) {
            return replacement + line.dropFirst(prefix.count)
        }
        if lower.hasPrefix("open "), !lower.hasPrefix("open app "), !lower.hasPrefix("open safari "),
           !lower.hasPrefix("open in safari "), !lower.hasPrefix("open in chrome "), !lower.contains("|") {
            return "open app " + line.dropFirst(5)
        }
        return line
    }
}

@MainActor extension Session {
    func record(_ label: String, since start: Date) {
        history.insert(Activity(label: label, seconds: Date().timeIntervalSince(start)), at: 0)
        history = Array(history.prefix(80))
    }

    func respond(_ text: String, speak: Bool = false, onScreenOnly: Bool = false) {
        let reply = text.isEmpty ? "No results." : String(text.prefix(40000))
        messages.append(Message(text: reply, onScreenOnly: onScreenOnly))
        #if !TESTING
        if !NSApp.isActive { Overlay.say(reply) }
        #endif
        if spoken && speak && reply.count < 1500 {
            speech.stopSpeaking(at: .immediate)
            speech.speak(AVSpeechUtterance(string: reply))
        }
    }

    func startTrip(_ trip: FlightRequest) {
        currentTrip = trip
        send("Search Google Flights", tool: "flightSearch")
    }

    func native(_ raw: String, tool: String?) async throws -> String? {
        if tool == "flightSearch", let trip = currentTrip {
            busy = "Opening Google Flights…"
            if trip.safari { try await SafariTools.open(trip.url) }
            else {
                try browser.open(trip.url)
                page = "Browser"
                try await browser.waitUntilReady()
                return try await readBuiltInFares(trip)
            }
            return trip.query + "\nCheck the filters in the browser, then choose Read fares here."
        }
        if tool != nil { return nil }
        let command = Commands.normalize(raw)
        let lower = command.lowercased()
        if ["flight form", "change dates", "change the dates", "change details"].contains(lower), var trip = currentTrip { trip.datesChecked = false; proposedTrip = trip; return "Adjust the details, then search." }
        if ["flight one way", "make it one way", "one way"].contains(lower), var trip = currentTrip { trip.roundTrip = false; return try await concierge(trip) }
        if let trip = FlightRequest.parse(command) {
            webHits = []
            return try await concierge(trip)
        }
        if ["read fares", "compare flights", "read flights"].contains(lower), let trip = currentTrip {
            busy = "Reading visible flight results…"
            let snapshot = try await (trip.safari ? SafariTools.currentPage() : browser.currentPage())
            return try trip.report(url: snapshot.url, text: snapshot.text)
        }
        if lower == "save last reply" || lower == "save results" {
            guard let last = messages.last(where: { !$0.user }) else { return "No reply to save." }
            return try files.save(last.text, name: "NOCA results.txt")
        }
        if lower == "choose folder" { files.chooseFolder(); return "Authorized folders: \(files.roots.count)" }
        if lower == "read safari page" || lower == "read current page in safari" || lower == "read the current safari page" {
            return String(try await SafariTools.currentPage().text.prefix(12000))
        }
        if lower.hasPrefix("explore page ") {
            return try await explore(String(command.dropFirst(13)))
        }
        if lower == "summarize safari page" {
            let snapshot = try await SafariTools.currentPage()
            return try await summarize(snapshot.text, goal: "Summarize this page.") + "\n" + snapshot.url.absoluteString
        }
        if lower == "summarize browser page" {
            let snapshot = try await browser.currentPage()
            return try await summarize(snapshot.text, goal: "Summarize this page.") + "\n" + snapshot.url.absoluteString
        }
        if lower.hasPrefix("summarize file ") {
            if files.scope.isEmpty { throw NeedsUser.folder }
            let body = try await files.handle("read | " + command.dropFirst(15)) ?? ""
            return try await summarize(body, goal: "Summarize this document.")
        }
        if lower.hasPrefix("chat: ") { return try await model(["tool": "chat", "text": String(command.dropFirst(6))]) }
        let choices = ["first", "second", "third", "fourth", "fifth"]
        if !webHits.isEmpty, let match = raw.lowercased().firstMatch(of: #/^(?:open|show|go to) (?:the )?(?:result )?([1-5]|first|second|third|fourth|fifth)(?: one| result| link)?[.!]?$/#) {
            let n = String(match.1)
            return try await openHit(choices.firstIndex(of: n) ?? ((Int(n) ?? 0) - 1))
        }
        if let direct = Intent.direct(command) {
            if direct.tool == "web" { return try await lookup(direct.arg, inferred: false) }
            try await checkBrowser()
            let snapshot = try await browser.currentPage()
            return try await summarize(snapshot.text, goal:direct.arg) + "\n" + snapshot.url.absoluteString
        }
        // "click the Equals button in Calculator" is an app control (skills), not a web page click.
        let appClick = lower.range(of: #"^click(?: on)? .+ (?:in|of|on) (?:the )?(?!this page|the page|page\b|browser|this site|site\b|website|tab\b|here\b)\S.*$"#, options: .regularExpression) != nil
        if lower.hasPrefix("browser click ") || lower.hasPrefix("click ") && !appClick && !lower.hasPrefix("click app control ") && !lower.hasPrefix("click safari link ") {
            let name = String(command.dropFirst(lower.hasPrefix("browser ") ? 14 : 6))
            page = "Browser"
            return try await browser.control(name)
        }
        if lower.hasPrefix("browser fill ") && !lower.hasPrefix("browser fill search ") {
            let parts = command.dropFirst(13).components(separatedBy: " | ")
            guard parts.count == 2 else { throw ActionError("Use Browser fill Field name | value") }
            page = "Browser"
            return try await browser.control(parts[0],value:parts[1])
        }
        if lower.hasPrefix("browser ") {
            busy = "Using the browser…"
            if let result = try await browser.handle(command) {
                if lower.hasPrefix("browser open ") || lower.hasPrefix("browser follow ") {
                    page = "Browser"
                    try await checkBrowser()
                }
                return result
            }
            return "Try browser open example.com, browser read or browser links."
        }
        if lower.hasPrefix("open in chrome ") {
            let value = String(command.dropFirst(15))
            guard let url = URL(string: value.contains("://") ? value : "https://" + value),
                  url.scheme == "https", url.user == nil, url.password == nil, WebTools.allowed(url),
                  let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.google.Chrome") else {
                throw ActionError("Use a public HTTPS address and install Chrome.")
            }
            let config = NSWorkspace.OpenConfiguration()
            config.arguments = ["--user-data-dir=" + root.appendingPathComponent(".cache/chrome-profile").path, "--no-first-run", url.absoluteString]
            config.createsNewApplicationInstance = true
            config.activates = focusSteal
            _ = try await NSWorkspace.shared.openApplication(at: app, configuration: config)
            return "Requested \(url.host ?? "website") in Chrome’s NOCA profile."
        }
        if let response = try await SafariTools.handle(command) { return response }
        let fileVerb = lower.components(separatedBy: "|")[0].trimmingCharacters(in: .whitespaces)
        if files.scope.isEmpty && ["read", "list", "search", "reveal", "move", "copy", "rename", "trash", "organize", "create"].contains(fileVerb) {
            throw NeedsUser.folder
        }
        if let response = try await files.handle(command) { return response }
        if let response = try await MacTools.handle(command) {
            // "open youtube", "open the second link": not an installed app, so let the planner decide unless an app was named outright.
            if response == MacTools.noApp && !raw.lowercased().hasPrefix("open app ") { return nil }
            return response
        }
        return nil
    }
}

struct ActionList: View {
    @ObservedObject var session: Session
    let groups = [
        ("Safari", ["Open example.com in Safari", "Search Google for ", "List Safari tabs", "Switch Safari tab 2", "Read Safari page", "Follow Safari link ", "Fill Safari search field with ", "Safari scroll down", "Safari back"]),
        ("Web", ["Find me movie tickets in Paris tonight", "Ask page ", "Open the first result", "Find me flights to Amsterdam", "Browser open example.com", "Explore page ", "Summarize browser page", "Summarize Safari page", "Browser links", "Browser click ", "Browser fill Field | value", "Browser read", "Browser follow ", "Open in Chrome example.com", "Save last reply"]),
        ("Files", ["Choose folder", "List files", "Find files named ", "Read file ", "Show in Finder ", "Create | path | text", "Copy | source | destination", "Rename | source | destination", "Move | source | destination", "Trash | path", "Summarize file ", "Organize | folder", "Undo files"]),
        ("Mac apps", ["Open app Calculator", "TextEdit document ", "Notes draft ", "Mail draft ", "Messages draft ", "Calendar today", "Calendar create Meeting | 2027-01-05T13:00:00Z", "Inspect app controls", "Click app control Back"])
    ]
    var body: some View {
        List {
            Text("Pick a command to edit it in the assistant. Return runs it.").foregroundStyle(.secondary)
            ForEach(groups, id: \.0) { group in
                Section(group.0) {
                    ForEach(group.1, id: \.self) { example in
                        Button {
                            session.draft = example
                            session.page = "Assistant"
                        } label: {
                            HStack {
                                Text(example)
                                Spacer()
                                Image(systemName: "arrow.up.left").foregroundStyle(.secondary)
                            }.contentShape(Rectangle())
                        }.buttonStyle(.plain)
                    }
                }
            }
        }
    }
}

struct ActivityPanel: View {
    @ObservedObject var session: Session
    var body: some View {
        VStack(alignment: .leading) {
            PerformancePanel(performance: session.performance, checkModel: { Task { await session.checkModel() } })
            HStack {
                Text("Recent actions").font(.headline)
                Spacer()
                Button("Unload model") { session.unload() }.disabled(session.locked)
                Button("Clear") { session.history.removeAll() }
            }
            List(session.history) { event in
                HStack {
                    Text(event.time, style: .time).foregroundStyle(.secondary)
                    Text(event.label)
                    Spacer()
                    Text(String(format: "%.2f s", event.seconds)).monospacedDigit()
                }
            }.overlay { if session.history.isEmpty { Text("No actions yet").foregroundStyle(.secondary) } }
        }.padding(20)
    }
}

@MainActor extension Session {
    func model(_ input: [String:String]) async throws -> String {
        guard !performance.highPressure else { throw ActionError("Waiting for memory pressure to fall. Try again later.") }
        if !(await engine.running) { busy = "Loading the model… (a few seconds after it sleeps)" }
        let result = try await engine.request(input)
        performance.track(pid: await engine.pid)
        try await checkpoint()
        guard let text = result["text"] else { throw ActionError(result["error"] ?? "No model response.") }
        return text
    }

    /// Round-trips a tiny prompt through the worker so "model running" is proven, not assumed.
    func checkModel() async {
        performance.modelStatus = "Testing…"
        performance.modelOK = nil
        do {
            let result = try await engine.request(["mode": "health"])
            performance.track(pid: await engine.pid)
            let text = result["text"] ?? result["error"] ?? "No response"
            performance.modelStatus = text
            performance.modelOK = text.hasPrefix("OK")
        } catch {
            performance.modelStatus = "FAIL · \(error.localizedDescription)"
            performance.modelOK = false
        }
    }

    func summarize(_ text: String, goal: String) async throws -> String {
        busy = "Reading locally…"
        return try await model(["mode": "summary", "text": String(goal.prefix(500)), "source": String(text.prefix(60000))])
    }

    func checkBrowser() async throws {
        while true {
            try await checkpoint()
            try await browser.waitUntilReady()
            do { _ = try await browser.currentPage(); return }
            catch let reason as NeedsUser { try await waitForUser(reason) }
        }
    }

    /// Personal-concierge flights: no form. Picks airports and dates, searches each destination, reads the fares and compares.
    func concierge(_ base: FlightRequest) async throws -> String {
        let places = base.to.lowercased().components(separatedBy: " or ").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        guard !base.from.isEmpty, !places.isEmpty else { return "Where are you flying from and to? For example: flights from Madrid to Bangkok." }
        var sections = [String](), prices = [(String, Double)]()
        for place in places.prefix(3) {
            var trip = base
            trip.from = FlightRequest.hub(base.from); trip.to = FlightRequest.hub(place)
            currentTrip = trip
            try await checkpoint()
            busy = "Searching \(trip.from) → \(trip.to)…"
            try browser.open(trip.url)
            page = "Browser"
            try await browser.waitUntilReady()
            try await checkBrowser()
            var report: String?, last = ""
            for _ in 0..<14 {
                try await checkpoint()
                if let snap = try? await browser.currentPage() {
                    last = snap.text
                    if let r = try? trip.report(url: snap.url, text: snap.text) { report = r; break }
                }
                try await Task.sleep(for: .milliseconds(1200))
            }
            let body = report ?? "I couldn’t read exact fares for this route yet. Open it in Browser to see them: " + trip.url.absoluteString
            if let m = body.range(of: #"[$€£]\s*\d[\d,]*"#, options: .regularExpression),
               let v = Double(body[m].filter { $0.isNumber }) { prices.append((trip.to, v)) }
            _ = last
            sections.append("✈ \(trip.from) → \(trip.to)\n" + body)
        }
        page = "Assistant"
        var reply = sections.joined(separator: "\n\n———\n\n")
        if prices.count > 1, let best = prices.min(by: { $0.1 < $1.1 }) { reply += "\n\nCheapest of these right now: " + best.0 + "." }
        let what = base.roundTrip ? "return, 1 adult" : "one way, 1 adult"
        reply += "\n\nWhat I assumed: " + what + "; " + base.assumed + ". I haven’t booked anything; check the details on the site first."
        reply += "\nSay “make it one way” or “change dates” to adjust."
        return reply
    }

    func readBuiltInFares(_ trip: FlightRequest) async throws -> String {
        busy = "Checking flight results…"
        var attempts = 0
        while attempts < 12 {
            try await checkpoint()
            try await browser.waitUntilReady()
            do {
                let snapshot = try await browser.currentPage()
                let result = try trip.report(url: snapshot.url, text: snapshot.text)
                page = "Assistant"
                return result
            } catch let reason as NeedsUser {
                try await waitForUser(reason)
            } catch {
                attempts += 1
                if attempts == 12 { throw error }
                try await Task.sleep(for: .milliseconds(500))
            }
        }
        throw ActionError("Review results in Browser and select Read fares.")
    }

    func explore(_ goal: String) async throws -> String {
        var seen = Set<URL>()
        for step in 1...4 {
            try await checkpoint()
            busy = "Reading page \(step) of 4…"
            try await browser.waitUntilReady()
            try await checkBrowser()
            let snapshot = try await browser.currentPage()
            let url = snapshot.url
            seen.insert(url)
            let options = try await browser.candidates().filter { !seen.contains($0.url) }
            let terms = Set(goal.lowercased().split { !$0.isLetter }.filter { $0.count > 2 })
            func score(_ label: String) -> Int { terms.filter { label.lowercased().contains($0) }.count }
            let links = Array(options.sorted { score($0.label) > score($1.label) }.prefix(8))
            if step < 4 && !links.isEmpty {
                let menu = links.enumerated().map { "\($0.offset + 1) \($0.element.label.prefix(56))" }.joined(separator: "\n")
                busy = "Choosing a link on \(url.host ?? "this page")…"
                let raw = try await model(["mode":"link", "text":String(goal.prefix(180)), "source":String(snapshot.text.prefix(320)), "links":menu])
                if let choice = Int(raw), (1...links.count).contains(choice) {
                    let link = links[choice - 1]
                    let alert = NSAlert()
                    alert.messageText = "Follow this link?"
                    alert.informativeText = link.label + "\n" + link.url.absoluteString
                    alert.addButton(withTitle: "Open")
                    alert.addButton(withTitle: "Take over")
                    Attention.ping()
                    defer { Attention.clear() }
                    guard autoMode || alert.runModal() == .alertFirstButtonReturn else { page = "Browser"; return "Stopped for manual browsing." }
                    try await checkpoint()
                    guard browser.webView.url == url, try await browser.candidates().contains(where: { $0 == link }) else { throw ActionError("Page changed. Try again.") }
                    let start = Date()
                    try browser.open(link.url)
                    try await browser.waitUntilReady()
                    record("Followed link", since: start)
                    continue
                }
            }
            return try await summarize(snapshot.text, goal: goal) + "\n\nSource: " + url.absoluteString
        }
        throw ActionError("Navigation limit reached.")
    }
}
