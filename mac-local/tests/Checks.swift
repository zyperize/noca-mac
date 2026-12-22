import Foundation

@main struct Checks {
    @MainActor static func main() async throws {
        for (request, query) in [
            ("can u find me movie tickets in paris tonight","movie tickets in paris tonight"),
            ("Could you look up jazz gigs in Madrid?", "jazz gigs in Madrid?"),
            ("Please find train times to Ghent", "train times to Ghent"),
            ("Search for hiking", "hiking")
        ] {
            precondition(Intent.direct(Commands.normalize(request)) == Intent(tool:"web",arg:query))
        }
        for request in ["Find my email", "find my passwords", "find me ~/foo", "what is 4+7", "find files named invoice"] {
            precondition(Intent.direct(Commands.normalize(request)) == nil)
        }
        precondition(Spoken.parse("stop") == .stop && Spoken.parse("Wait, stop!") == .stop && Spoken.parse("never mind") == .stop)
        precondition(Spoken.parse("what are you doing?") == .status && Spoken.parse("what’s this") == .explain)
        precondition(Spoken.parse("point to the Send button in Mail") == .point(name: "Send", app: "Mail"))
        precondition(Spoken.parse("where is the share button") == .point(name: "share", app: nil))
        for request in ["where is Paris", "stop the music on youtube", "what is this page about", "find my email", "cancel my subscription"] {
            precondition(Spoken.parse(request) == nil, request)
        }
        let unsolicited = try Intent.decode(#"{"tool":"web","arg":"Louvre","then":"save"}"#,request:"when is the Louvre open?")
        precondition(unsolicited.then == "")
        let requested = try Intent.decode(#"{"tool":"calendar","arg":"","then":"note"}"#,request:"Put my appointments in a note")
        precondition(requested.then == "note")
        precondition((try? Intent.decode(#"{"tool":"shell","arg":"whoami","then":""}"#,request:"test")) == nil)
        let skillIntent = try Intent.decode(#"{"tool":"skill","arg":"volume up","then":""}"#,request:"turn the volume up")
        precondition(skillIntent.tool == "skill")
        for (arg, skill) in [("volume up",Skill.volumeStep(10)),("volume down",.volumeStep(-10)),("volume set 30",.volumeSet(30)),("volume mute",.mute(true)),
                             ("volume unmute",.mute(false)),("dark on",.dark(true)),("dark toggle",.dark(nil)),("screenshot",.screenshot),("minimise",.minimiseAll),
                             ("lock",.lock),("close windows",.closeWindows(nil)),("close windows Safari",.closeWindows("Safari")),("quit Safari",.quit("Safari")),
                             ("hide Slack",.hide("Slack")),("switch Google Chrome",.switchTo("Google Chrome"))] {
            precondition(Skill.parse(arg) == skill, arg)
        }
        for bad in ["volume set 300","volume set x","quit ","quit a\"; do shell script \"x","dance"] { precondition(Skill.parse(bad) == nil, bad) }
        precondition(Skill.quit("Safari").destructive && Skill.lock.destructive && !Skill.volumeStep(10).destructive)
        for label in Skills.blockedWords + ["Transfer funds", "Complete purchase", "S\u{200B}end", "Se\u{00AD}nd", "S\u{2060}end", "S\u{034F}end", "ｓｅｎｄ", "ѕеnd", "ѕеոԁ", "dеlete",
                                            "Sénd", "𝗦𝗲𝗻𝗱", "Send_Now", "Place\u{00A0}Order", "Place\nOrder", "SEND", "Εdit",
                                            "Buy\u{200B}now", "Send\u{00AD}Now", "Send™", "Send²", "Pay①", "Buy\u{3164}now", "ｓｅｎｄ\u{FEFF}now", "ꜱᴇɴᴅ", "ᴘᴀʏ", "pɑy", "ınstall", "ΡΑΥ", "АССЕРТ",
                                            "🆂🅴🅽🅳", "🅢🅔🅝🅓", "S e n d", "S.e.n.d", "PΔY", "ΔLLOW", "sμbmit"] {
            precondition(Skills.isBlocked(label), label)
        }
        for label in ["Equals", "Display", "Posture", "Sender", "Back", "Envoyer le message", "送信する", "Appleでサインイン", "キャンセル", "Отмена", "Ακύρωση", "보내기", "7", "÷", "", "µTorrent", "5 μm", "Δx", "Next", "A B C", "Продолжить", "ОТМЕНА", "ΑΚΥΡΟ"] {
            precondition(!Skills.isBlocked(label), label)
        }
        for press in [Skills.press, Ocr.press] {
            do { _ = try await press("S\u{200B}end", "Mail"); fatalError("Pressed a blocked label") } catch { precondition(error.localizedDescription.contains("won’t press"), error.localizedDescription) }
        }
        // The local API returns only the caller's own replies, and never text read from the screen.
        let asked = Message(text: "stop", user: true)
        let chat = [Message(text: "EARLIER"), asked, Message(text: "Nothing is running."), Message(text: "SCREEN", onScreenOnly: true), Message(text: "what is this", user: true), Message(text: "LATER")]
        let shared = RemoteServer.shareable(chat, after: asked.id)
        precondition(shared.count == 2 && shared[0] == "Nothing is running." && !shared[1].contains("SCREEN"))
        precondition(RemoteServer.shareable(chat, after: UUID()).isEmpty)
        for text in ["Inspect app controls", "please  inspect app controls ", "Can you INSPECT APP CONTROLS"] { precondition(Commands.readsScreen(text), text) }
        precondition(!Commands.readsScreen("open youtube"))
        let session = Session()
        _ = session.handle(.status, "status")
        precondition(session.messages.last?.onScreenOnly == true)
        let volumeScript = try Skills.script(.volumeSet(30), front: nil)
        precondition(volumeScript.contains("output volume 30"))
        precondition((try? Skills.script(.closeWindows(nil), front: nil)) == nil)
        var trip = FlightRequest.parse("Find me flights from London to Amsterdam")!
        precondition(trip.from == "London" && trip.to == "Amsterdam" && trip.ready && !trip.assumed.isEmpty)
        let wish = FlightRequest.parse("find cheap flights from spain to thailand or vietnam anytime this year")!
        precondition(wish.from == "Spain" && wish.to.lowercased() == "thailand or vietnam", wish.from + "|" + wish.to)
        precondition(FlightRequest.hub("Thailand") == "Bangkok" && FlightRequest.hub("spain") == "Madrid" && FlightRequest.hub("LIS") == "LIS")
        precondition(!trip.safari)
        precondition(Commands.normalize("Open example.com") == "browser open example.com")
        precondition(Commands.normalize("Open example.com in Safari") == "safari open example.com")
        precondition(Commands.normalize("Search for hiking") == "browser search hiking")
        precondition(NeedsUser.challenge(URL(string: "https://consent.google.com/")!, text: "", safari: false)?.target == .browser)
        precondition(NeedsUser.challenge(URL(string: "https://example.com/login")!, text: "", safari: true)?.target == .safari)
        precondition(NeedsUser.challenge(URL(string: "https://example.com")!, text: "Sign in", safari: false) == nil)
        trip.datesChecked = true
        precondition(trip.ready)
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.dateFormat = "MMM d"
        let sample = """
        \(df.string(from: trip.departure)) \(df.string(from: trip.returning))
        Round trip
        London
        Amsterdam
        7:40 AM
        STN
        9:50 AM
        AMS
        €158
        round trip
        Nonstop1 hr 10 mineasyJet
        6:25 AM
        LHR
        8:50 AM
        AMS
        €171
        round trip
        Nonstop1 hr 25 minBritish Airways
        """
        let report = try trip.report(url: trip.url, text: sample)
        precondition(report.contains("min · easyJet") && report.contains("€158") && report.contains("British Airways"))
        precondition((try? trip.report(url: trip.url, text: "London Amsterdam €100")) == nil)
        precondition((try? trip.report(url: URL(string: "https://example.com")!, text: sample)) == nil)
        for value in ["file:///etc/hosts", "http://127.0.0.1", "https://a.internal", "https://u:p@example.org"] {
            precondition(!WebTools.allowed(URL(string: value)!))
        }
        let fm = FileManager.default
        let book = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString).resolvingSymlinksInPath()
        try fm.createDirectory(at: book, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: book) }
        UserDefaults.standard.set(false, forKey: "autoMode") // these checks cover the guarded (non-auto) behavior
        let files = FileTools()
        files.roots = [book]
        try Data("hello".utf8).write(to: book.appendingPathComponent("sample.txt"))
        try fm.createSymbolicLink(at: book.appendingPathComponent("link"), withDestinationURL: book.deletingLastPathComponent())
        let list = try await files.handle("search | sample")
        let contents = try await files.handle("read | sample.txt")
        precondition(list?.contains("sample.txt") == true && contents == "hello")
        for path in ["../escape", "link/outside"] {
            do { _ = try await files.handle("read | " + path); fatalError("Escaped folder") } catch {}
        }
        // Auto mode, new files: neither letter case nor a linked folder may get past the path check.
        UserDefaults.standard.set(true, forKey: "autoMode")
        for folder in ["Library", "library", "LIBRARY", ".ssh"] {
            do { _ = try await files.handle("create | ~/\(folder)/noca-check-missing/x | x"); fatalError("Reached " + folder) }
            catch { precondition(error.localizedDescription.contains("app data"), "\(folder): \(error.localizedDescription)") }
        }
        let outside = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString).resolvingSymlinksInPath()
        try fm.createDirectory(at: outside, withIntermediateDirectories: true)
        try fm.createSymbolicLink(at: book.appendingPathComponent("away"), withDestinationURL: outside)
        for path in ["away/new.txt", "away/a/new.txt"] {
            do { _ = try await files.handle("create | " + path + " | x"); fatalError("Followed a link") }
            catch { precondition(error.localizedDescription.contains("symbolic link"), error.localizedDescription) }
        }
        _ = try await files.handle("create | allowed.txt | x")
        precondition(fm.fileExists(atPath: book.appendingPathComponent("allowed.txt").path))
        try fm.removeItem(at: outside)
        UserDefaults.standard.set(false, forKey: "autoMode")
        files.revoke(book)
        precondition(files.results.isEmpty)
        let hits = [
            WebHit(title: "Cheap flights to Hanoi - SpamDeals", url: URL(string: "https://cheapflights-deals.example.com/x")!, snippet: "Book now"),
            WebHit(title: "Hanoi flights", url: URL(string: "https://www.kayak.com/flights/hanoi")!, snippet: "Compare flights to Hanoi"),
            WebHit(title: "Flights", url: URL(string: "https://x.example.com/?gclid=abc")!, snippet: "flights hanoi"),
        ]
        precondition(Rank.best(hits, "cheap flights to hanoi") == 1, "Ranking should pick the reputable, relevant, non-ad result")
        print("Flight parsing, browser guardrails, file search, preview and revocation passed.")
    }
}
