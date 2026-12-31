import SwiftUI
import AppKit

/// Renders the real views to PNG files, light and dark: `screens <out folder> <prefix>`.
/// Compiled with -D TESTING; add -D REDESIGN for the views that only the new layout has.
@main struct Screens {
    @MainActor static func main() throws {
        let out = URL(fileURLWithPath: CommandLine.arguments[1]), prefix = CommandLine.arguments[2]
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)

        func snap<V: View>(_ view: V, _ size: NSSize, _ name: String, dark: Bool) throws {
            let framed = view.frame(width: size.width, height: size.height).background(Color(nsColor: .windowBackgroundColor)).tint(accent)
            let host = NSHostingView(rootView: framed)
            let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: false)
            window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            window.contentView = host
            window.orderFrontRegardless()
            RunLoop.main.run(until: Date().addingTimeInterval(1))
            guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width) * 2, pixelsHigh: Int(size.height) * 2, bitsPerSample: 8,
                                             samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return }
            rep.size = size
            host.cacheDisplay(in: host.bounds, to: rep)
            try rep.representation(using: .png, properties: [:])?.write(to: out.appendingPathComponent("\(prefix)-\(name)-\(dark ? "dark" : "light").png"))
            window.orderOut(nil)
        }

        let size = NSSize(width: 750, height: 600)
        for dark in [false, true] {
            let empty = Session()
            try snap(Home(session: empty), size, "home", dark: dark)
            let chat = Session()
            chat.messages = [
                Message(text: "set a timer for 10 minutes", user: true),
                Message(text: "I’ll remind you in 10 min: Timer"),
                Message(text: "what's an 18% tip on 64 split 2 ways", user: true),
                Message(text: "Tip 11.52, total 75.52, 37.76 each"),
                Message(text: "snap this window to the left", user: true),
                Message(text: "Moved Safari"),
            ]
            #if REDESIGN
            for (i, took) in [(1, 0.04), (3, 0.02), (5, 0.06)] { chat.messages[i].took = took }
            #endif
            try snap(Home(session: chat), size, "chat", dark: dark)
            #if REDESIGN
            try snap(QuickBar(session: chat, since: 4).padding(20), NSSize(width: 640, height: 190), "quickbar", dark: dark)
            #endif
        }
        print("screens written to \(out.path)")
    }
}
