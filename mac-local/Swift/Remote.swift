import Foundation
import Network
import SwiftUI

/// Optional local API so another program or agent (Claude, Codex, a test script) can ask NOCA to do something.
/// Off by default. Loopback only, bearer token, no browser origins. Requests run through the normal assistant,
/// so approvals, hard blocks and Auto mode behave exactly as they do when you type.
@MainActor final class RemoteServer {
    static let shared = RemoteServer()
    private var port: UInt16 = 0
    static var enabled: Bool { UserDefaults.standard.bool(forKey: "remoteEnabled") }
    static let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("NOCA Mac")
    static var file: URL { dir.appendingPathComponent("remote.json") }

    private var listener: NWListener?
    private var token = ""

    /// Starts or stops the listener to match the setting. Safe to call repeatedly.
    func apply(_ session: Session) {
        listener?.cancel(); listener = nil
        try? FileManager.default.removeItem(at: Self.file)
        guard Self.enabled else { return }
        token = Self.makeToken()
        do {
            let params = NWParameters.tcp
            params.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
            let l = try NWListener(using: params)
            l.newConnectionHandler = { [weak self] c in Task { @MainActor in self?.serve(c, session) } }
            // Publish the port and token only once the listener really owns the port, so a squatter on a fixed port can never collect them.
            l.stateUpdateHandler = { [weak self, weak l] state in
                Task { @MainActor in
                    guard let self, let l, self.listener === l else { return }
                    switch state {
                    case .ready:
                        guard let port = l.port?.rawValue else { return }
                        self.port = port
                        try? FileManager.default.createDirectory(at: Self.dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
                        if let json = try? JSONSerialization.data(withJSONObject: ["port": Int(port), "token": self.token]),
                           (try? json.write(to: Self.file, options: .atomic)) != nil {
                            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: Self.file.path)
                        }
                    case .failed, .cancelled:
                        try? FileManager.default.removeItem(at: Self.file)
                    default: break
                    }
                }
            }
            listener = l
            l.start(queue: .main)
        } catch { listener = nil }
    }

    private static func makeToken() -> String {
        var b = [UInt8](repeating: 0, count: 32)
        _ = SecRandomCopyBytes(kSecRandomDefault, b.count, &b)
        return b.map { String(format: "%02x", $0) }.joined()
    }

    private final class Box { var data = Data() }

    private func serve(_ c: NWConnection, _ session: Session) {
        c.start(queue: .main)
        let box = Box()
        func receive() {
            c.receive(minimumIncompleteLength: 1, maximumLength: 16384) { [weak self] data, _, done, err in
                if let data { box.data.append(data) }
                if err != nil || box.data.count > 65536 { return c.cancel() }
                if let req = Self.parse(box.data) {
                    Task { @MainActor in
                        let (code, body) = await self?.handle(req, session) ?? (500, ["error": "gone"])
                        let out = (try? JSONSerialization.data(withJSONObject: body)) ?? Data()
                        let head = "HTTP/1.1 \(code) \(code == 200 ? "OK" : "Error")\r\nContent-Type: application/json\r\nContent-Length: \(out.count)\r\nConnection: close\r\n\r\n"
                        c.send(content: Data(head.utf8) + out, completion: .contentProcessed { _ in c.cancel() })
                    }
                } else if done { c.cancel() } else { receive() }
            }
        }
        receive()
    }

    private struct Req { let method: String, path: String, headers: [String: String], body: Data }

    private static func parse(_ d: Data) -> Req? {
        guard let end = d.range(of: Data("\r\n\r\n".utf8)) else { return nil }
        let lines = String(decoding: d[..<end.lowerBound], as: UTF8.self).components(separatedBy: "\r\n")
        let first = lines[0].split(separator: " ")
        guard first.count >= 2 else { return nil }
        var h = [String: String]()
        for l in lines.dropFirst() { if let i = l.firstIndex(of: ":") { h[l[..<i].lowercased()] = l[l.index(after: i)...].trimmingCharacters(in: .whitespaces) } }
        let body = d[end.upperBound...]
        guard body.count >= (Int(h["content-length"] ?? "0") ?? 0) else { return nil }
        return Req(method: String(first[0]), path: String(first[1]), headers: h, body: Data(body))
    }

    /// What the caller may see: only the replies to its own request (up to the next one), without text meant for the user's eyes.
    static func shareable(_ messages: [Message], after id: UUID) -> [String] {
        messages.drop { $0.id != id }.dropFirst().prefix { !$0.user }.map {
            $0.onScreenOnly ? "NOCA showed the answer on this Mac’s screen. It doesn’t share that text with other apps." : $0.text
        }
    }

    private func handle(_ r: Req, _ s: Session) async -> (Int, [String: Any]) {
        let host = r.headers["host"] ?? ""
        guard ["127.0.0.1:\(port)", "localhost:\(port)"].contains(host), r.headers["origin"] == nil else {
            return (403, ["error": "forbidden"])
        }
        guard !token.isEmpty, r.headers["authorization"] == "Bearer " + token else { return (401, ["error": "bad token"]) }
        if r.method == "GET" && r.path == "/status" { return (200, ["ok": true, "busy": s.busy]) }
        guard r.method == "POST" && r.path == "/run",
              let obj = try? JSONSerialization.jsonObject(with: r.body) as? [String: Any],
              let text = (obj["text"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty, text.count < 2000
        else { return (400, ["error": "POST /run with {\"text\": \"...\"}"]) }
        // Working through whatever is on screen is for the person at this Mac only.
        guard !text.lowercased().contains("do:") else { return (403, ["error": "do: requests must be typed in NOCA"]) }
        guard !s.locked else { return (409, ["error": "NOCA is busy", "busy": s.busy]) }

        let start = s.messages.count
        let limit = min(max(obj["timeout"] as? Double ?? 120, 5), 600)
        let deadline = Date().addingTimeInterval(limit)
        s.send(text)
        guard s.messages.count > start else { return (409, ["error": "not accepted"]) }
        let mine = s.messages[start].id
        func replies() -> [String] { Self.shareable(s.messages, after: mine) }
        while Date() < deadline {
            try? await Task.sleep(for: .milliseconds(400))
            if let w = s.waiting { return (200, ["status": "needs_user", "detail": w.reason, "replies": replies()]) }
            if s.busy.isEmpty { break }
        }
        let status = s.busy.isEmpty ? "done" : "timeout"
        var out: [String: Any] = ["status": status, "replies": replies()]
        // Menu names are read off the user's screen, so those cards stay on this Mac.
        let cards = s.choices.filter { !$0.command.hasPrefix("menu | ") && !$0.command.hasPrefix("do:") }
        if !cards.isEmpty { out["choices"] = cards.map { ["title": $0.title, "command": $0.command] } }
        return (200, out)
    }
}

/// Settings ▸ Tools switch for the local API.
struct RemoteSetting: View {
    @ObservedObject var session: Session
    @AppStorage("remoteEnabled") private var on = false
    var body: some View {
        Toggle("Let other apps and agents call NOCA", isOn: $on).onChange(of: on) { _, _ in RemoteServer.shared.apply(session) }
        Text("Off by default. On: a local-only API on this Mac, protected by a private token in your Library folder. Requests run like typed ones, so approvals and blocks still apply. Use `python3 mac-local/noca_remote.py \"open youtube\"` or add `--mcp` to run it as an MCP server for Claude or Codex.")
            .font(.caption).foregroundStyle(.secondary)
    }
}
