import AppKit
import Foundation

@MainActor
enum SafariTools {
    enum Failure: LocalizedError {
        case invalidURL
        case script(String)
        var errorDescription: String? {
            switch self {
            case .invalidURL: return "Enter a valid HTTP or HTTPS website."
            case .script(let detail): return detail
            }
        }
    }

    private static let script = """
    on safariCommand(op, arg)
        tell application "Safari"
            if op is "tabs" then
                set output to ""
                repeat with w in windows
                    set wi to index of w
                    set ti to 0
                    repeat with t in tabs of w
                        set ti to ti + 1
                        set output to output & wi & "." & ti & " " & (name of t) & " — " & (URL of t) & linefeed
                    end repeat
                end repeat
                return output
            else if op is "switch" then
                set parts to my splitIndex(arg)
                set index of window (item 1 of parts) to 1
                set current tab of front window to tab (item 2 of parts) of front window
                activate
                return "Switched Safari tab."
            else if op is "back" then
                do JavaScript "history.back(); 'Going back.'" in current tab of front window
            else if op is "up" then
                do JavaScript "window.scrollBy(0, -window.innerHeight * 0.8); 'Scrolled up.'" in current tab of front window
            else if op is "down" then
                do JavaScript "window.scrollBy(0, window.innerHeight * 0.8); 'Scrolled down.'" in current tab of front window
            else if op is "js" then
                do JavaScript arg in current tab of front window
            end if
        end tell
    end safariCommand
    on splitIndex(s)
        set AppleScript's text item delimiters to "."
        set p to text items of s
        set AppleScript's text item delimiters to ""
        return {(item 1 of p) as integer, (item 2 of p) as integer}
    end splitIndex
    """

    private static func run(_ op: String, _ arg: String = "") throws -> String {
        guard let source = NSAppleScript(source: script) else {
            throw Failure.script("Could not compile Safari automation.")
        }
        let event = NSAppleEventDescriptor(eventClass: 0x61736372, eventID: 0x70736272,
                                           targetDescriptor: nil, returnID: -1, transactionID: 0)
        let args = NSAppleEventDescriptor.list()
        args.insert(NSAppleEventDescriptor(string: op), at: 1)
        args.insert(NSAppleEventDescriptor(string: arg), at: 2)
        event.setParam(args, forKeyword: 0x2d2d2d2d)
        event.setParam(NSAppleEventDescriptor(string: "safaricommand"), forKeyword: 0x736e616d)
        var error: NSDictionary?
        let result = source.executeAppleEvent(event, error: &error)
        if let error {
            let code = error[NSAppleScript.errorNumber] as? Int ?? 0
            let detail = error[NSAppleScript.errorMessage] as? String ?? "Safari automation failed."
            if code == -1743 {
                throw NeedsUser(.automation, "Allow NOCA Mac to control Safari, then resume.")
            }
            if detail.localizedCaseInsensitiveContains("JavaScript from Apple Events") {
                throw NeedsUser(.safari, "Safari blocks page scripting. Review Develop → Allow JavaScript from Apple Events, or stop and use the built-in browser without changing Safari settings.")
            }
            throw Failure.script(detail)
        }
        return result.stringValue ?? ""
    }

    static func open(_ url: URL) async throws {
        guard let scheme = url.scheme?.lowercased(), ["https", "http"].contains(scheme),
              WebTools.allowed(url) else { throw Failure.invalidURL }
        guard let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Safari") else {
            throw Failure.script("Safari is unavailable.")
        }
        let config = NSWorkspace.OpenConfiguration()
        config.activates = focusSteal
        _ = try await NSWorkspace.shared.open([url], withApplicationAt: app, configuration: config)
    }

    private static func literal(_ s: String) throws -> String {
        let data = try JSONSerialization.data(withJSONObject: s, options: [.fragmentsAllowed])
        return String(decoding: data, as: UTF8.self)
    }

    static func currentPage() async throws -> (url: URL, text: String) {
        let snapshot = try run("js", "JSON.stringify({url: location.href, text: (location.hostname==='www.google.com' && location.pathname.startsWith('/travel/flights') ? [...document.querySelectorAll('input[aria-label]')].filter(e => /^(Departure|Return)$/.test(e.getAttribute('aria-label'))).map(e => e.value).join(' ') + String.fromCharCode(10) : '') + (document.body ? document.body.innerText.slice(0, 30000) : '')})")
        guard let data = snapshot.data(using: .utf8),
              let object = try JSONSerialization.jsonObject(with: data) as? [String: String],
              let address = object["url"], let url = URL(string: address),
              ["https", "http"].contains(url.scheme?.lowercased() ?? ""),
              url.host != nil, let text = object["text"] else {
            throw Failure.script("Safari did not return a readable web page.")
        }
        if let reason = NeedsUser.challenge(url, text: text, safari: true) { throw reason }
        return (url, text)
    }

    private static func website(_ value: String) throws -> URL {
        let raw = value.trimmingCharacters(in: .whitespacesAndNewlines)
        let full = raw.contains("://") ? raw : "https://" + raw
        guard let url = URL(string: full), let host = url.host, host.contains("."),
              ["http", "https"].contains(url.scheme?.lowercased() ?? ""),
              url.user == nil, url.password == nil else { throw Failure.invalidURL }
        return url
    }

    static func handle(_ text: String) async throws -> String? {
        let input = text.trimmingCharacters(in: .whitespacesAndNewlines)
        func remainder(_ prefixes: [String]) -> String? {
            for prefix in prefixes where input.lowercased().hasPrefix(prefix) {
                let value = String(input.dropFirst(prefix.count)).trimmingCharacters(in: .whitespacesAndNewlines)
                if !value.isEmpty { return value }
            }
            return nil
        }
        let lower = input.lowercased()
        if ["list safari tabs", "show safari tabs", "safari tabs"].contains(lower) { return try run("tabs") }
        if ["safari back", "go back in safari"].contains(lower) { return try run("back") }
        if ["scroll down in safari", "safari scroll down"].contains(lower) { return try run("down") }
        if ["scroll up in safari", "safari scroll up"].contains(lower) { return try run("up") }
        if ["read safari page", "read the current safari page", "read current page in safari"].contains(lower) {
            return try run("js", "document.body ? document.body.innerText.slice(0, 12000) : ''")
        }
        if let tab = remainder(["switch safari tab ", "switch to safari tab "]) {
            let index = tab.contains(".") ? tab : "1." + tab
            guard index.range(of: #"^[1-9][0-9]{0,3}\.[1-9][0-9]{0,3}$"#, options: .regularExpression) != nil else {
                throw Failure.script("Use a tab number or window.tab, such as 1.2.")
            }
            return try run("switch", index)
        }
        if let query = remainder(["google search ", "search google for ", "search google ", "search safari for "]) {
            var components = URLComponents(string: "https://www.google.com/search")!
            components.queryItems = [URLQueryItem(name: "q", value: query)]
            guard let url = components.url else { throw Failure.invalidURL }
            try await open(url)
            return "Opened Google search in Safari."
        }
        if let label = remainder(["follow safari link ", "click safari link "]) {
            _ = try await currentPage()
            let value = try literal(label)
            return try run("js", """
            (() => { const label = \(value); const a = Array.from(document.querySelectorAll('a[href]')).find(x => x.innerText.trim().toLowerCase() === label.toLowerCase() && /^https?:$/.test(x.protocol)); if (!a) return 'Link not found.'; location.href = a.href; return 'Opened link.'; })()
            """)
        }
        if let query = remainder(["fill safari search field with ", "fill safari search "]) {
            _ = try await currentPage()
            let value = try literal(query)
            return try run("js", """
            (() => { const e = document.querySelector('input[type="search"], input[name="q"]'); if (!e || e.disabled || e.readOnly || (e.type !== 'search' && e.type !== 'text')) return 'Search field not found.'; e.focus(); e.value = \(value); e.dispatchEvent(new Event('input', {bubbles:true})); e.dispatchEvent(new Event('change', {bubbles:true})); return 'Filled search field.'; })()
            """)
        }
        if let site = remainder(["open in safari ", "open safari website ", "safari open ", "open safari "]) {
            let url = try website(site)
            try await open(url)
            return "Opened \(url.host ?? "website") in Safari."
        }
        return nil
    }
}
