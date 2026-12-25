import AppKit
import SwiftUI
import WebKit

@MainActor
final class WebTools: NSObject, ObservableObject, WKNavigationDelegate, WKUIDelegate, WKDownloadDelegate {
    @Published var address = ""
    @Published var status = ""
    @Published var loading = false
    private(set) lazy var webView: WKWebView = {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()
        config.preferences.javaScriptCanOpenWindowsAutomatically = false
        if !UserDefaults.standard.bool(forKey: "askCookies") {
            config.userContentController.addUserScript(WKUserScript(source: Self.cookieScript, injectionTime: .atDocumentEnd, forMainFrameOnly: true))
        }
        let view = WKWebView(frame: .zero, configuration: config)
        view.navigationDelegate = self
        view.uiDelegate = self
        return view
    }()


    /// Rejects cookie banners in any language: known banner vendors first, then a "Reject"-style button, then
    /// "Manage / Settings" ▸ switch every optional toggle off ▸ "Save". Only acts inside something that talks about cookies.
    static let cookieScript = #"""
    (() => {
      // Never touch checkout, payment or sign-in pages.
      if (/checkout|cart|payment|billing|order|signin|sign-in|login|account/i.test(location.pathname)) return;
      const TAIL = '(?: (?:all|cookies?|optional|non-?essential|essential|necessary|only|and close|and exit))*[.!]?$';
      const mk = alts => new RegExp('^(?:' + alts + ')' + TAIL, 'i');
      const REJECT = mk('accept (?:only )?(?:essential|necessary|required|strictly necessary)(?: cookies)?|(?:essential|necessary|required) cookies only|use necessary cookies only|allow (?:only )?(?:essential|necessary)|reject|decline|deny|refuse|disagree|only necessary|only essential|only required|necessary only|continue without accepting|tout refuser|refuser|continuer sans accepter|rechazar|solo necesarias|alle ablehnen|ablehnen|nur notwendige|nur erforderliche|rifiuta|solo necessari|rejeitar|recusar|alles weigeren|weigeren|alleen noodzakelijke|avvis alle|avvisa alla|odrzuć wszystkie|odmítnout vše');
      const MANAGE = mk('manage( settings| preferences| options| choices)?|more options|customi[sz]e( settings)?|cookie settings|cookie preferences|gérer mes choix|paramétrer|personnaliser|configurar cookies|personalizar|cookie-einstellungen|einstellungen verwalten|personalizza|gerir cookies|cookie-instellingen');
      const SAVE = mk('save (settings|preferences|my choices|and close|and exit)|save & exit|confirm my choices|confirm choices|confirm selection|enregistrer( mes choix)?|confirmer mes choix|guardar (preferencias|configuración)|auswahl bestätigen|salva preferenze|opslaan');
      const KNOWN = ['#onetrust-reject-all-handler', '#CybotCookiebotDialogBodyButtonDecline', '#didomi-notice-disagree-button',
        'button[data-testid="uc-deny-all-button"]', '.fc-cta-do-not-consent', 'button.sp_choice_type_REJECT_ALL', '#sp-cc-rejectall-link'];
      // Only elements whose own id/class says cookie/consent are treated as a consent banner.
      const CONTAINERS = '[class*=cookie i],[id*=cookie i],[class*=consent i],[id*=consent i],[id*=onetrust],[id*=didomi],[id*=cookiebot],[id^=sp_message],[class*=cmp-],[id*=cmp-]';
      const BTN = 'button,[role=button],input[type=button],input[type=submit]';
      const label = e => (e.innerText || e.value || e.getAttribute('aria-label') || '').trim().replace(/\s+/g, ' ');
      const vis = e => e.getClientRects().length > 0 && getComputedStyle(e).visibility !== 'hidden';
      // Banners without cookie/consent in their id or class (e.g. TCF dialogs): a dialog or overlay whose own text is about cookies/privacy.
      const OVERLAY = '[role=dialog],[aria-modal=true],[class*=modal i],[class*=banner i],[class*=privacy i],[id*=privacy i],[class*=overlay i]';
      const bannerOf = e => e.closest(CONTAINERS) || ((o) => o && o.innerText.length < 5000 && /cookie|consent|privacy/i.test(o.innerText) ? o : null)(e.closest(OVERLAY));
      let stage = 0, tries = 0;
      const done = () => clearInterval(timer);
      const step = () => {
        if (++tries > 18) return done();
        for (const q of KNOWN) { const e = document.querySelector(q); if (e && vis(e)) { e.click(); return done(); } }
        const btns = [...document.querySelectorAll(BTN)].filter(vis);
        let b = btns.find(e => REJECT.test(label(e)) && bannerOf(e));
        if (b) { b.click(); return done(); }
        if (stage === 0) {
          b = btns.find(e => MANAGE.test(label(e)) && bannerOf(e));
          if (b) { stage = 1; b.click(); }
          return;
        }
        for (const box of document.querySelectorAll(CONTAINERS)) {
          box.querySelectorAll('input[type=checkbox]:checked:not(:disabled)').forEach(c => c.click());
          box.querySelectorAll('[role=switch][aria-checked=true]:not([aria-disabled=true])').forEach(c => c.click());
        }
        const s = btns.find(e => (SAVE.test(label(e)) || REJECT.test(label(e))) && bannerOf(e));
        if (s) { setTimeout(() => s.click(), 350); return done(); }
      };
      const timer = setInterval(step, 700);
    })();
    """#

    static func clearStoredData() async {
        let store = WKWebsiteDataStore.default()
        await store.removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), modifiedSince: .distantPast)
    }

    enum Failure: LocalizedError {
        case invalidURL, noPage, message(String)
        var errorDescription: String? {
            switch self {
            case .invalidURL: return "Use a public HTTP or HTTPS website."
            case .noPage: return "Open a browser page first."
            case .message(let text): return text
            }
        }
    }

    // Reject local names, IP literals, credentials and nonstandard ports.
    // WebKit may still load subresources from other hosts on a public page.
    static func allowed(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased(), ["https", "http"].contains(scheme),
              let host = url.host?.lowercased(), host.contains("."),
              url.user == nil, url.password == nil,
              url.port == nil || url.port == (scheme == "https" ? 443 : 80) else { return false }
        let labels = host.split(separator: ".", omittingEmptySubsequences: false)
        guard labels.count >= 2, labels.allSatisfy({ !$0.isEmpty && $0.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") } }),
              let last = labels.last, (last.allSatisfy({ $0.isLetter }) || last.hasPrefix("xn--")),
              !["localhost", "local", "internal", "lan", "home", "test", "invalid"].contains(String(last)) else { return false }
        return true
    }

    func open(_ url: URL) throws {
        guard Self.allowed(url) else { throw Failure.invalidURL }
        address = url.absoluteString
        loading = true
        status = "Loading…"
        webView.load(URLRequest(url: url))
    }

    func evaluate(_ code: String, arguments: [String: Any] = [:]) async throws -> Any {
        guard let url = webView.url, Self.allowed(url) else { throw Failure.noPage }
        return try await webView.callAsyncJavaScript(code, arguments: arguments, in: nil, contentWorld: .defaultClient) ?? NSNull()
    }

    /// Clicks "Reject all" on a Google consent page. False if no such button was found.
    func rejectConsent() async throws -> Bool {
        let r = try await evaluate("""
            const b = [...document.querySelectorAll('button,[role=button],input[type=submit]')]
              .find(e => /^(reject all|tout refuser|rechazar todo|alle ablehnen|rifiuta tutto|rejeitar tudo|alles afwijzen)/i.test((e.innerText || e.value || '').trim()));
            if (b) { b.click(); return true } return false
            """)
        return r as? Bool == true
    }

    func currentPage() async throws -> (url: URL, text: String) {
        if let url = webView.url, let reason = NeedsUser.challenge(url, text: "", safari: false) { throw reason }
        if let url = webView.url, (try await evaluate("return [...document.querySelectorAll('input[type=password]')].some(e => e.getClientRects().length > 0)") as? Bool) == true {
            throw NeedsUser(.browser, "Finish signing in on " + (url.host ?? "this page") + ", then resume.")
        }
        let result = try await evaluate("return {url: location.href, text: (location.hostname==='www.google.com' && location.pathname.startsWith('/travel/flights') ? [...document.querySelectorAll('input[aria-label]')].filter(e => /^(Departure|Return)$/.test(e.getAttribute('aria-label'))).map(e => e.value).join(' ') + String.fromCharCode(10) : '') + (document.body?.innerText || '').slice(0, 30000)}")
        guard let data = result as? [String: Any], let raw = data["url"] as? String,
              let url = URL(string: raw), Self.allowed(url), let text = data["text"] as? String else {
            throw Failure.noPage
        }
        if let reason = NeedsUser.challenge(url, text: (webView.title ?? "") + "\n" + text, safari: false) { throw reason }
        return (url, text)
    }

    func handle(_ text: String) async throws -> String? {
        let input = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = input.lowercased()
        guard lower.hasPrefix("browser ") else { return nil }
        let command = String(input.dropFirst(8)).trimmingCharacters(in: .whitespacesAndNewlines)
        let action = command.lowercased()
        func rest(_ prefix: String) -> String? {
            guard action.hasPrefix(prefix) else { return nil }
            let value = String(command.dropFirst(prefix.count)).trimmingCharacters(in: .whitespacesAndNewlines)
            return value.isEmpty ? nil : value
        }
        if let site = rest("open ") {
            let raw = site.contains("://") ? site : "https://" + site
            guard let url = URL(string: raw) else { throw Failure.invalidURL }
            try open(url)
            return "Opened browser page."
        }
        if action != "back" { _ = try await currentPage() }
        if action == "read" { return try await currentPage().text }
        if action == "back" {
            guard webView.canGoBack else { return "No previous browser page." }
            webView.goBack()
            return "Went back."
        }
        if action == "links" {
            let value = try await evaluate("""
                return Array.from(document.querySelectorAll('a[href]')).slice(0, 100)
                .map(a => ({label: (a.innerText || a.getAttribute('aria-label') || '').trim().slice(0, 180), url: a.href}))
                .filter(a => /^https?:/.test(a.url))
                """)
            guard let links = value as? [[String: String]] else { return "No links found." }
            return links.map { "\($0["label"] ?? ""): \($0["url"] ?? "")" }.joined(separator: "\n")
        }
        if let label = rest("follow ") {
            let value = try await evaluate("""
                const a = Array.from(document.querySelectorAll('a[href]')).find(a =>
                  (a.innerText || a.getAttribute('aria-label') || '').trim().toLowerCase() === label.toLowerCase());
                return a ? a.href : '';
                """, arguments: ["label": label])
            guard let raw = value as? String, let url = URL(string: raw) else { return "Link not found." }
            try open(url)
            return "Opened link."
        }
        if action == "scroll down" || action == "scroll up" {
            _ = try await evaluate("window.scrollBy(0, window.innerHeight * direction * 0.8)", arguments: ["direction": action == "scroll down" ? 1 : -1])
            return "Scrolled."
        }
        if let query = rest("fill search ") {
            let result = try await evaluate("""
                const e = document.querySelector('input[type="search"], input[name="q"]');
                if (!e || e.disabled || e.readOnly || !['text', 'search'].includes(e.type)) return false;
                e.focus(); e.value = query;
                e.dispatchEvent(new Event('input', {bubbles:true}));
                e.dispatchEvent(new Event('change', {bubbles:true}));
                return true;
                """, arguments: ["query": query])
            return (result as? Bool == true) ? "Filled search field." : "Search field not found."
        }
        return nil
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard let url = navigationAction.request.url, Self.allowed(url) else {
            if navigationAction.targetFrame?.isMainFrame == true {
                loading = false
                status = "Blocked an unsupported address."
            }
            decisionHandler(.cancel)
            return
        }
        if navigationAction.shouldPerformDownload {
            decisionHandler(.download)
        } else if navigationAction.targetFrame == nil {
            if navigationAction.navigationType == .linkActivated { webView.load(navigationAction.request) }
            decisionHandler(.cancel)
        } else {
            decisionHandler(.allow)
        }
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationResponse: WKNavigationResponse,
                 decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void) {
        guard let url = navigationResponse.response.url, Self.allowed(url) else {
            decisionHandler(.cancel)
            return
        }
        decisionHandler(navigationResponse.canShowMIMEType ? .allow : .download)
    }

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        loading = true
        status = "Loading…"
    }
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        loading = false
        address = webView.url?.absoluteString ?? ""
        status = ""
    }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        loading = false
        status = error.localizedDescription
    }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        loading = false
        status = error.localizedDescription
    }
    func webView(_ webView: WKWebView, didReceive challenge: URLAuthenticationChallenge,
                 completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        if challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust {
            completionHandler(.performDefaultHandling, nil)
        } else {
            completionHandler(.cancelAuthenticationChallenge, nil)
        }
    }
    func webView(_ webView: WKWebView, navigationAction: WKNavigationAction, didBecome download: WKDownload) {
        download.delegate = self
    }
    func webView(_ webView: WKWebView, navigationResponse: WKNavigationResponse, didBecome download: WKDownload) {
        download.delegate = self
    }
    func download(_ download: WKDownload, decideDestinationUsing response: URLResponse,
                  suggestedFilename: String, completionHandler: @escaping (URL?) -> Void) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = URL(fileURLWithPath: suggestedFilename).lastPathComponent
        panel.begin { result in completionHandler(result == .OK ? panel.url : nil) }
    }
    func download(_ download: WKDownload, didFailWithError error: Error, resumeData: Data?) {
        status = error.localizedDescription
    }
}

private struct BrowserWebView: NSViewRepresentable {
    let browser: WebTools
    func makeNSView(context: Context) -> WKWebView { browser.webView }
    func updateNSView(_ nsView: WKWebView, context: Context) {}
}

struct BrowserPanel: View {
    @ObservedObject var browser: WebTools
    var body: some View {
        VStack(spacing: 8) {
            HStack {
                Button {
                    browser.webView.goBack()
                } label: { Image(systemName: "chevron.left") }.accessibilityLabel("Back")
                TextField("Search or enter an address", text: $browser.address)
                    .onSubmit { navigate() }
                Button("Go") { navigate() }
                Button { if let url = browser.webView.url { Task { try? await SafariTools.open(url) } } } label: { Image(systemName: "safari") }
                    .help("Open this page in Safari").accessibilityLabel("Open this page in Safari")

            }
            if browser.loading { ProgressView().controlSize(.small) }
            if !browser.status.isEmpty {
                Text(browser.status).font(.caption).foregroundStyle(.secondary)
            }
            BrowserWebView(browser: browser)
                .id(ObjectIdentifier(browser))
                .frame(minHeight: 160)
                .overlay {
                    if browser.address.isEmpty && !browser.loading {
                        ContentUnavailableView("No page open", systemImage: "globe", description: Text("Type an address or a search above."))
                    }
                }
        }
    }
    private func navigate() {
        let query = browser.address.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return }
        let raw = query.contains("://") ? query : "https://" + query
        do {
            if !query.contains("://") && (query.contains(" ") || !query.contains(".")) {
                var components = URLComponents(string: "https://www.google.com/search")!
                components.queryItems = [URLQueryItem(name: "q", value: query)]
                try browser.open(components.url!)
                return
            }
            guard let url = URL(string: raw) else { throw WebTools.Failure.invalidURL }
            try browser.open(url)
        } catch { browser.status = error.localizedDescription }
    }
}

extension WebTools {
    struct Candidate: Equatable {
        let label: String
        let url: URL
    }

    func waitUntilReady() async throws {
        for _ in 0..<150 {
            try Task.checkCancellation()
            if !webView.isLoading && !loading {
                if !status.isEmpty { throw Failure.message(status) }
                return
            }
            try await Task.sleep(for: .milliseconds(100))
        }
        throw Failure.message("Page load timed out. Check the browser and retry.")
    }

    func candidates() async throws -> [Candidate] {
        let result = try await evaluate("""
            return [...document.querySelectorAll('a[href]')].filter(a => a.getClientRects().length && !a.hasAttribute('download'))
                .slice(0, 60).map(a => ({title:(a.innerText || a.getAttribute('aria-label') || '').trim().slice(0,90), href:a.href}))
            """)
        return (result as? [[String:String]] ?? []).compactMap { row -> Candidate? in
            guard let label = row["title"], !label.isEmpty, let raw = row["href"], raw.count < 1500,
                  let url = URL(string: raw), Self.allowed(url), url.scheme == "https" else { return nil }
            return Candidate(label: label, url: url)
        }.prefix(24).map { $0 }
    }
}

struct WebWorkspace: View {
    @ObservedObject var session: Session
    @State private var goal = ""
    var body: some View {
        VStack(spacing: 10) {
            BrowserPanel(browser: session.browser)
            Divider()
            if !session.busy.isEmpty {
                HStack {
                    Text(session.busy).foregroundStyle(.secondary)
                    Spacer()
                    if session.waiting == nil {
                        Button(session.paused ? "Resume" : "Pause") { session.paused.toggle() }
                        Button("Stop") { session.stop() }
                    }
                }
            } else {
                HStack {
                    TextField("Ask about this page or find a link…", text: $goal)
                        .textFieldStyle(.roundedBorder).onSubmit { explore() }
                    Button("Explore") { explore() }.disabled(goal.isEmpty)
                    Toggle("Use Safari", isOn: $session.useSafari).toggleStyle(.switch).controlSize(.small)
                    Button("Summarize") { session.send("Summarize browser page"); session.page = "Assistant" }
                    Button { session.resetBrowser() } label: { Image(systemName: "trash") }.help("Close page and clear saved browser data").accessibilityLabel("Clear browser data")
                }
                if session.currentTrip?.safari == false {
                    Button("Read fares") { session.send("Read fares"); session.page = "Assistant" }
                }
                if let result = session.messages.last, !result.user {
                    Text(result.text).font(.caption).lineLimit(2).foregroundStyle(.secondary)
                }
            }
        }.padding(14)
    }
    func explore() {
        guard !goal.isEmpty else { return }
        session.send("Explore page " + goal)
        goal = ""
        session.page = "Assistant"
    }
}
