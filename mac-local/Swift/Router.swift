import SwiftUI
import WebKit

struct Intent: Decodable, Equatable {
    let tool: String
    var arg = ""
    var then = ""

    static let tools: Set<String> = ["unsupported","web","page","files","read","launch","note","mail","message","document",
                                     "calendar","tabs","windows","cursor","display","time","chat","clarify","skill","text","play","site","beat"]
    static let drafts = ["note":"Notes draft ", "mail":"Mail draft ", "message":"Messages draft ", "document":"TextEdit document "]
    static func decode(_ raw: String, request: String) throws -> Self {
        guard let start = raw.firstIndex(of: "{"), let end = raw.lastIndex(of: "}"), start < end,
              var result = try? JSONDecoder().decode(Self.self, from: Data(raw[start...end].utf8)),
              tools.contains(result.tool), result.arg.count <= 1000 else {
            throw ActionError("I couldn’t match that to a tool. Try a shorter request or pick a command.")
        }
        let targets = ["save":"save|export", "note":"notes?", "document":"textedit|document", "mail":"mail|email", "message":"message|imessage"]
        let followUp = result.then
        result.then = ""
        if let target = targets[followUp],
           request.range(of: "(?i)\\b(" + target + ")\\b", options: .regularExpression) != nil,
           request.range(of: #"(?i)\b(save|put|draft|copy|write|export|add|create|make|paste)\b"#, options: .regularExpression) != nil {
            result.then = followUp
        }
        if result.tool == "web" && result.arg.isEmpty { result.arg = request }
        return result
    }

    /// "open safari and go to apple.com" -> "Steps: open safari → go to apple.com". Only splits before a known action verb.
    static func chain(_ s: String) -> String? {
        guard !s.hasPrefix("Steps: "), !s.contains("|"), s.count < 400 else { return nil }
        let verbs = "open|play|text|message|take|close|quit|make|create|search|find|go to|visit|turn|mute|lock|hide|volume|press|click|draft"
        let parts = s.replacingOccurrences(of: #"(?i)[\s,]+(?:and then|then|and|,)\s+(?=(?:"# + verbs + #")\b)"#, with: "\u{1}", options: .regularExpression)
            .components(separatedBy: "\u{1}").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        return (2...4).contains(parts.count) ? "Steps: " + parts.joined(separator: " → ") : nil
    }

    static func privateRequest(_ s: String) -> Bool {
        s.range(of: #"(?i)(\b(my|our|passwords?|credentials?|secret|token|keychain|clipboard|emails?|messages?|inbox|contacts?|files?|folders?|documents?|downloads?|desktop|finder|local|macbook|calendar|notes|passport|account|api key|private|ssn)\b|@|/Users/|~/|\d{7,})"#, options: .regularExpression) != nil
    }

    static func direct(_ input: String) -> Self? {
        let q = input.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = q.lowercased()
        if lower.hasPrefix("browser search ") { return Self(tool: "web", arg: String(q.dropFirst(15))) }
        if lower.hasPrefix("ask page ") { return Self(tool: "page", arg: String(q.dropFirst(9))) }
        guard !q.contains("|"), !privateRequest(q), q.count <= 240, !q.contains("\n"),
              q.range(of: #"(?i)\b(then|and (?:save|draft|send|open|write|put)|on this (?:mac|page)|this website|this page|in safari|on my|in the folder)\b"#, options: .regularExpression) == nil else { return nil }
        let stripped = q.replacingOccurrences(of: #"(?i)^(?:(?:hey|please|can you|can u|could you|would you|will you|could u|pls)[, ]+)*(?:find(?: me)?|look up|look for|search(?: the web)?(?: for)?|google|research|compare prices for|show me where to get)\s+"#, with: "", options: .regularExpression)
        if stripped != q && !stripped.isEmpty { return Self(tool: "web", arg: stripped) }
        return nil
    }
}

struct WebHit: Identifiable {
    let title: String
    let url: URL
    let snippet: String
    var id: String { url.absoluteString }
}


/// Picks the one result worth opening: reputable, likely to hold the answer, never an ad.
enum Rank {
    static let strong: Set<String> = ["wikipedia.org", "britannica.com", "reuters.com", "apnews.com", "bbc.com", "bbc.co.uk", "nytimes.com", "theguardian.com", "npr.org", "nasa.gov", "who.int", "mayoclinic.org", "clevelandclinic.org", "nih.gov", "cdc.gov", "developer.apple.com", "support.apple.com", "developer.mozilla.org", "docs.python.org", "learn.microsoft.com", "github.com", "stackoverflow.com", "imdb.com", "rottentomatoes.com", "timeanddate.com", "weather.com", "accuweather.com", "nerdwallet.com", "consumerreports.org", "rtings.com", "lonelyplanet.com", "tripadvisor.com", "skyscanner.net", "skyscanner.com", "kayak.com", "booking.com", "expedia.com", "arstechnica.com", "theverge.com", "wired.com", "investopedia.com", "healthline.com"]
    static let weak: Set<String> = ["pinterest.com", "quora.com", "facebook.com", "instagram.com", "tiktok.com", "twitter.com", "x.com", "reddit.com", "ehow.com", "answers.com", "medium.com", "linkedin.com", "youtube.com"]
    static let stop: Set<String> = ["the", "and", "for", "with", "what", "whats", "how", "who", "where", "when", "are", "from", "that", "this", "about", "best", "can", "does", "you", "your", "near", "find", "search", "look", "google"]

    static func host(_ url: URL) -> String {
        let h = (url.host ?? "").lowercased()
        return h.hasPrefix("www.") ? String(h.dropFirst(4)) : h
    }
    static func matches(_ host: String, _ set: Set<String>) -> Bool { set.contains { host == $0 || host.hasSuffix("." + $0) } }

    static func score(_ hit: WebHit, _ query: String, index: Int) -> Double {
        let h = host(hit.url), q = query.lowercased()
        var s = Double(8 - index) * 0.5
        if matches(h, strong) { s += 6 }
        if matches(h, weak) { s -= 5 }
        if h.hasSuffix(".gov") || h.hasSuffix(".edu") || h.contains(".gov.") || h.contains(".edu.") { s += 5 }
        else if h.hasSuffix(".org") { s += 1 }
        if h.contains("coupon") || h.contains("deal") || h.contains("promo") { s -= 3 }
        // Does the page look like it holds the answer?
        let words = q.split { !$0.isLetter && !$0.isNumber }.map(String.init).filter { $0.count > 2 && !stop.contains($0) }
        let text = (hit.title + " " + hit.snippet + " " + h).lowercased()
        if !words.isEmpty { s += 6 * Double(words.filter { text.contains($0) }.count) / Double(words.count) }
        if q.contains("flight") && matches(h, ["kayak.com", "skyscanner.net", "skyscanner.com", "expedia.com", "google.com"]) { s += 3 }
        if q.contains("hotel") && matches(h, ["booking.com", "tripadvisor.com", "expedia.com", "kayak.com"]) { s += 3 }
        if q.range(of: #"\b(error|api|docs?|install|fix|how to|code|swift|python|javascript)\b"#, options: .regularExpression) != nil && matches(h, ["stackoverflow.com", "github.com", "developer.apple.com", "developer.mozilla.org", "docs.python.org", "learn.microsoft.com"]) { s += 3 }
        if q.range(of: #"\\b(order|delivery|takeaway)\\b"#, options: .regularExpression) != nil && matches(h, ["ubereats.com", "doordash.com", "grubhub.com", "glovoapp.com", "just-eat.com", "justeat.com", "deliveroo.com", "wolt.com", "dominos.com", "pizzahut.com", "papajohns.com", "instacart.com", "uber.com"]) { s += 5 }
        if q.contains("youtube") || q.contains("video") || q.contains("trailer") { if h.contains("youtube.com") { s += 6 } }
        if q.range(of: #"\b(reddit|forum|opinions?|reviews?)\b"#, options: .regularExpression) != nil && matches(h, ["reddit.com"]) { s += 6 }
        if hit.url.absoluteString.range(of: #"[?&](gclid|msclkid|gad_source|utm_source=ad)"#, options: .regularExpression) != nil { s -= 20 }
        return s
    }

    static func best(_ hits: [WebHit], _ query: String) -> Int? {
        hits.indices.filter { !host(hits[$0].url).contains("google.") }.max { score(hits[$0], query, index: $0) < score(hits[$1], query, index: $1) }
    }
}

extension WebTools {
    func searchHits() async throws -> [WebHit] {
        let values = try await evaluate("""
            const hits = [];
            for (const a of document.querySelectorAll('a[href]')) {
              let u = new URL(a.href);
              const redirect = u.hostname==='www.google.com' && u.pathname==='/url';
              if (a.closest('.result--ad')) continue;
              if (u.hostname.endsWith('duckduckgo.com') && u.pathname.startsWith('/l/')) { const t=u.searchParams.get('uddg'); if(t) { try { u=new URL(t); } catch { continue; } } }
              const h = a.querySelector('h3') || a.closest('h3') || (a.matches('[data-testid="result-title-a"],.result__a') ? a : null);
              if ((!h && !redirect) || !a.getClientRects().length) continue;
              const clean = s => (s || '').trim().replace(/\\s+/g,' ');
              const title = clean((h || a).innerText).slice(0,175);
              if (redirect) {
                const target=u.searchParams.get('url') || u.searchParams.get('q');
                if(target?.startsWith('https://')) { try { u=new URL(target); } catch { continue; } }
              }
              if (a.closest('#tads,#tadsb,#bottomads,[data-text-ad],[data-ad-slot],[aria-label="Ads"]')) continue;
              const card = a.closest('[data-hveid], .g, [data-text-ad]') || a.parentElement;
              if (card && /^\\s*(sponsored|ad)\\b/i.test(card.innerText || '')) continue;
              if (/\\/aclk|googleadservices|doubleclick|[?&](gclid|msclkid|gad_source)=/i.test(a.href + u.href)) continue;
              if (u.hostname==='maps.google.com' || /^(❯|›|more results|view all)/i.test(title)) continue;
              if (!title || u.protocol !== 'https:' || (!redirect && u.hostname === location.hostname)) continue;
              let snippet = '';
              for(let e=a.parentElement, i=0; e && i<7; i++,e=e.parentElement){
                if(e.querySelectorAll('h3').length>1 || e.querySelectorAll('a[href*="/url?"]').length>1) break;
                const desc=e.querySelector('[data-sncf], .VwiC3b, [data-content-feature="1"], .result__snippet, [data-result="snippet"]');
                if(desc && desc.innerText.trim()){snippet=desc.innerText.trim();break;}
                const body=clean(e.innerText);
                const label=clean(a.innerText);
                if(body.startsWith(label) && body.length>label.length+20) {snippet=body.slice(label.length);break;}
              }
              const domain = clean(a.innerText).slice(title.length).trim().split(' ')[0];
              const source = /^[a-z0-9.-]+[.][a-z]+$/i.test(domain) ? domain : '';
              hits.push({title:source ? title+' · '+source : title,url:u.href,snippet:clean(snippet).slice(0,230)});
              if(hits.length>=20) break;
            }
            return hits;
            """)
        var seen = Set<String>()
        return (values as? [[String:String]] ?? []).compactMap { row -> WebHit? in
            guard let raw = row["url"], let url = URL(string: raw), Self.allowed(url), url.scheme == "https",
                  raw.count < 4096, seen.insert(raw).inserted, let title = row["title"] else { return nil }
            return WebHit(title: title, url: url, snippet: row["snippet"] ?? "")
        }.prefix(8).map { $0 }
    }
}

@MainActor extension Session {
    func approvePlan(_ title: String, _ detail: String) -> Bool {
        if autoMode { return true }
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = detail
        alert.addButton(withTitle: "Continue")
        alert.addButton(withTitle: "Cancel")
        Attention.ping()
        defer { Attention.clear() }
        return alert.runModal() == .alertFirstButtonReturn
    }

    func lookup(_ query: String, inferred: Bool) async throws -> String {
        guard !query.isEmpty else { throw ActionError("What should I search for?") }
        if inferred || Intent.privateRequest(query) || query.count > 240 {
            guard approvePlan("Search the web in the built-in browser?", query) else { return "Cancelled." }
        }
        currentTrip = nil
        webHits = []
        if useSafari { return try await lookupInSafari(query) }
        busy = "Searching the web…"
        // DuckDuckGo first: its links name the real site (Google now hides it behind opaque redirects) and mark ads. Google is the fallback.
        for duck in [true, false] {
            var c = URLComponents(string: duck ? "https://html.duckduckgo.com/html/" : "https://www.google.com/search")!
            c.queryItems = duck ? [URLQueryItem(name: "q", value: query)] : [URLQueryItem(name:"q",value:query), URLQueryItem(name:"hl",value:"en")]
            c.percentEncodedQuery = c.percentEncodedQuery?.replacingOccurrences(of:"+",with:"%2B")
            try browser.open(c.url!)
            page = "Browser"
            try await checkBrowser()
            for attempt in 0..<6 {
                try await checkpoint()
                guard let address = browser.webView.url else { break }
                if duck { guard address.host?.hasSuffix("duckduckgo.com") == true else { break } }
                else {
                    guard address.host == "www.google.com", address.path == "/search",
                          let sent = URLComponents(url:address, resolvingAgainstBaseURL:false)?.queryItems?.first(where: { $0.name == "q" })?.value,
                          sent == query || sent.replacingOccurrences(of:"+",with:" ") == query else {
                        return "The page changed. Review it in Browser before continuing."
                    }
                }
                let hits = (try await browser.searchHits()).filter { duck ? !Rank.host($0.url).hasSuffix("duckduckgo.com") : true }
                if !hits.isEmpty {
                    webHits = hits
                    guard let pick = duck ? Rank.best(hits, query) : 0 else { page = "Browser"; return "I couldn’t find a trustworthy result. Review the search in Browser." }
                    let others = duck ? hits.enumerated().filter { $0.offset != pick }.prefix(3).map { "\($0.offset + 1). " + Rank.host($0.element.url) } : []
                    let opened = try await openHit(pick)
                    return opened + (query.hasPrefix("order ") ? " I’ll stop before paying: choose items, then add your address and card yourself and press Place order." : "") + (duck ? " I picked " + Rank.host(hits[pick].url) + " as the most reputable result likely to answer “" + query + "”; ads are skipped." : " It was the top non-ad Google result for “" + query + "”.") + (others.isEmpty ? "" : " Say “open result N” for another: " + others.joined(separator: ", ") + ".")
                }
                if attempt < 5 { try await Task.sleep(for: .milliseconds(400)); try await checkBrowser() }
            }
        }
        return "I opened the search but couldn’t extract individual results. Review the page in Browser."
    }

    /// Safari mode: the search runs in the user's real Safari window. Reading it back needs
    /// Safari ▸ Develop ▸ Allow JavaScript from Apple Events; without it we just open the page.
    func lookupInSafari(_ query: String) async throws -> String {
        busy = "Searching in Safari…"
        var c = URLComponents(string: "https://www.google.com/search")!
        c.queryItems = [URLQueryItem(name:"q",value:query),URLQueryItem(name:"hl",value:"en")]
        try await SafariTools.open(c.url!)
        try await Task.sleep(for: .seconds(2))
        guard let page = try? await SafariTools.currentPage() else {
            return "Opened Google for “\(query)” in Safari. Turn on Develop ▸ Allow JavaScript from Apple Events if you want me to read results back."
        }
        return try await summarize(page.text, goal: query)
    }

    func openHit(_ index: Int) async throws -> String {
        guard webHits.indices.contains(index) else { throw ActionError("Choose one of the listed results.") }
        let hit = webHits[index]
        busy = "Opening \(hit.url.host ?? "result")…"
        page = "Browser"
        try browser.open(hit.url)
        try await checkBrowser()
        return "Opened \(hit.title). Ask about this page below."
    }

    func inferAction(_ request: String) async throws -> String {
        if let done = try await menuCommand(request) { return done }
        if let job = Agent.parse(request) { return try await agent(job) }
        busy = "Choosing a tool…"
        let raw = try await model(["mode":"plan","text":request])
        let plan = try Intent.decode(raw, request: request)
        let text: String
        switch plan.tool {
        case "web":
            text = try await lookup(plan.arg, inferred: true)
        case "page":
            guard approvePlan("Read the current browser page locally?", browser.webView.url?.host ?? "NOCA browser") else { return "Cancelled." }
            text = try await runNativeStep("Ask page " + request,tool:nil) ?? "No page open."
        case "text":
            while true {
                do { return try await composeText(plan.arg) }
                catch let reason as NeedsUser { try await waitForUser(reason) }
            }
        case "site":
            guard let url = URL(string: plan.arg) else { return "I couldn’t read that address." }
            if url.scheme == "http" || url.scheme == "https" {
                busy = "Opening " + (url.host ?? "site") + "…"
                try browser.open(url)
                page = "Browser"
                try await checkBrowser()
                return "Opened " + (url.host ?? plan.arg) + "."
            }
            let cfg = NSWorkspace.OpenConfiguration()
            return (try? await NSWorkspace.shared.open(url, configuration: cfg)) != nil ? "Opened that settings page." : "That settings page didn’t open."
        case "play":
            busy = "Opening YouTube…"
            var c = URLComponents(string: "https://www.youtube.com/results")!
            c.queryItems = [URLQueryItem(name: "search_query", value: plan.arg)]
            try browser.open(c.url!)
            page = "Browser"
            try await checkBrowser()
            return "Opened YouTube results for “\(plan.arg)”."
        case "skill":
            while true {
                do { return try await runSkill(plan.arg) }
                catch let reason as NeedsUser { try await waitForUser(reason) }
            }
        case "beat":
            busy = "Making a beat…"
            return try await model(["tool":"beat","text":request])
        case "windows","cursor","display","time":
            text = try await model(["tool":plan.tool,"text":request])
        case "chat":
            return try await model(["tool":"chat","text":request])
        case "unsupported":
            return "I can’t do that one. I don’t control timers, reminders, calls, media or device settings, and I never buy, send or delete for you. If you want to read about it instead, say “search” and what to look up."
        case "clarify":
            choices = [
                Choice(title: "Just answer", detail: "The local model", summary: "Treat it as a question or a writing task and answer here, with no tools.", command: "chat: " + request),
                Choice(title: "Search the web", detail: "Google, in NOCA’s own browser", summary: "Look up “\(request)” and show the best results as cards.", command: "browser search " + request),
                Choice(title: "Do it on screen", detail: "Step by step in the app in front", summary: "NOCA reads that window and works through: \(request)", command: "do: " + request),
            ]
            return "I wasn’t sure what you meant, so here are a few things I can do with that."
        default:
            let commands = ["calendar":"Calendar today","tabs":"List Safari tabs","files":"Search | "+plan.arg,
                            "read":"Read | "+plan.arg,"launch":"Open app "+plan.arg]
            if ["files","read","launch"].contains(plan.tool) && (plan.arg.isEmpty || plan.arg.contains("|")) {
                throw ActionError("Which file or app do you mean?")
            }
            if ["files","read","calendar","tabs"].contains(plan.tool), let preview = commands[plan.tool] {
                guard approvePlan("Use this local tool?", preview) else { return "Cancelled." }
            }
            let command: String
            if let draft = Intent.drafts[plan.tool], !plan.arg.isEmpty { command = draft + plan.arg }
            else if let action = commands[plan.tool] { command = action }
            else { throw ActionError("Please include the text you want to draft.") }
            guard let value = try await runNativeStep(command, tool:nil) else { throw ActionError("No matching action.") }
            text = value
        }
        guard !plan.then.isEmpty, text != "Cancelled.", !text.isEmpty else { return text }
        try await checkpoint()
        if plan.then == "save" {
            return text + "\n\n" + (try files.save(text, name:"NOCA results.txt"))
        }
        if let prefix = Intent.drafts[plan.then] {
            let action = try await MacTools.handle(prefix + String(text.prefix(3000))) ?? "Draft unavailable."
            return text + "\n\n" + action
        }
        return text
    }
}

extension WebTools {
    // Keep references in WebKit's isolated world. User text is passed as data.
    func control(_ requested: String, value: String? = nil) async throws -> String {
        try await waitUntilReady()
        let snapshot = try await currentPage()
        let label = requested.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !label.isEmpty, label.count < 150 else { throw Failure.message("Give the exact visible control name.") }
        guard value != nil || !Skills.isBlocked(label) else { throw Failure.message("Please complete this action yourself in Browser.") }
        let name = UUID().uuidString
        let result = try await evaluate("""
            const norm = s => (s || '').trim().replace(/[→↗›»]+$/g,'').trim().replace(/\\s+/g,' ').toLowerCase();
            const title = e => norm(e.getAttribute('aria-label') || e.labels?.[0]?.innerText || e.innerText || e.placeholder || e.title || (e.type==='submit'?e.value:''));
            // Everything the control says about itself: a page can name a "Buy" button "Next" for screen readers only.
            const labels = e => [e.getAttribute('aria-label'), ...(e.getAttribute('aria-labelledby')||'').split(/\\s+/).map(i=>i&&document.getElementById(i)?.innerText),
                ...[...(e.labels||[])].map(l=>l.innerText), e.innerText, e.textContent, e.tagName==='INPUT'?e.value:'',
                ...[e,...e.querySelectorAll('*')].flatMap(n=>[n.getAttribute('aria-label'),n.getAttribute('title'),n.getAttribute('alt'),getComputedStyle(n,'::before').content,getComputedStyle(n,'::after').content])].filter(Boolean);
            const selector = fill ? 'textarea,input[type=text],input[type=search],input:not([type])' : 'button,a[href],[role=button],input[type=submit],input[type=button]';
            const matches = [...document.querySelectorAll(selector)].filter(e=>e.getClientRects().length && !e.disabled && title(e)===norm(label));
            if(matches.length!==1) return 'No unique visible match. Use the exact label or take over in Browser.';
            const e=matches[0];
            if (fill && (e.readOnly || /password|card|secret|otp|verification|one.time|pin|token|cc-|cvv/i.test([e.autocomplete,e.name,e.id,title(e)].join(' ')))) return 'Enter sensitive values yourself in Browser.';
            if(!fill && /^(pay|confirm payment|place order|buy|book now|send|publish|delete|erase|transfer|sign in|log in|allow|grant|accept|agree)\\b/i.test(title(e))) return 'Please complete this action yourself in Browser.';
            // Links too: a page can make a button look like a link.
            if(!fill && new RegExp(blocked,'i').test(title(e))) return 'Please complete this action yourself in Browser.';
            if(e.href && !/^https?:/.test(e.href)) return 'Unsupported link.';
            const said=labels(e);
            globalThis.__nocaPending={e,name,title,original:title(e),labels,said:JSON.stringify(said),href:e.href,location:location.href};
            return said;
            """, arguments:["fill":value != nil,"label":label,"name":name,"blocked":Skills.blocked.replacingOccurrences(of:"(?i)",with:"")])
        guard let said = result as? [String] else { throw Failure.message(result as? String ?? "Couldn’t locate that control.") }
        guard value != nil || !said.contains(where: { Skills.isBlocked($0) }) else { throw Failure.message("Please complete this action yourself in Browser.") }
        let alert = NSAlert()
        alert.messageText = value == nil ? "Click “\(label)”?" : "Fill “\(label)”?"
        alert.informativeText = (snapshot.url.host ?? "Browser") + (value.map { "\n" + $0 } ?? "")
        alert.addButton(withTitle:"Continue")
        alert.addButton(withTitle:"Cancel")
        Attention.ping()
        defer { Attention.clear() }
        guard autoMode || alert.runModal() == .alertFirstButtonReturn else { return "Cancelled." }
        try Task.checkCancellation()
        guard webView.url == snapshot.url else { throw Failure.message("The page changed. Try again.") }
        let applied = try await evaluate("""
            const p=globalThis.__nocaPending;
            delete globalThis.__nocaPending;
            if(!p || p.name!==name || p.location!==location.href || !p.e.isConnected || p.e.disabled || !p.e.getClientRects().length || p.e.href!==p.href || p.title(p.e)!==p.original || (!fill && JSON.stringify(p.labels(p.e))!==p.said)) return false;
            if(fill) {
              if(!['text','search','textarea'].includes(p.e.type)) return false;
              p.e.focus(); p.e.value=value;
              for(const type of ['input','change']) p.e.dispatchEvent(new Event(type,{bubbles:true}));
              return p.e.value===value;
            }
            p.e.click(); return true;
            """,arguments:["name":name,"fill":value != nil,"value":value ?? ""])
        guard applied as? Bool == true else { throw Failure.message("The control changed. Check Browser before retrying.") }
        return value == nil ? "Clicked \(label). Check Browser for the result." : "Filled \(label)."
    }
}
