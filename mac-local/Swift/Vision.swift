import AppKit
import CoreImage
import ImageIO
import Vision

/// Fallback for controls the Accessibility tree leaves unlabeled (Calculator keys, some Electron apps):
/// read the app's window with on-device Vision OCR and click the text that matches. Nothing leaves the Mac.
enum Ocr {
    static func press(_ label: String, in app: String) async throws -> String {
        guard !Skills.isBlocked(label) else { throw ActionError("I won’t press “\(label)” for you. Do that one yourself.") }
        guard CGPreflightScreenCaptureAccess() else {
            throw Skills.needs(.screenRecording, "Switch NOCA Mac on under Screen Recording in the Settings window I just opened, then quit and reopen NOCA Mac so macOS applies it, and ask again.")
        }
        guard AXIsProcessTrusted() else {
            throw Skills.needs(.accessibility, "Switch NOCA Mac on under Accessibility in the Settings window I just opened, then quit and reopen NOCA Mac so macOS applies it, and ask again.")
        }
        return try await Task.detached { try find(label, app) }.value
    }

    private static func capture(_ app: String) throws -> (image: CGImage, window: (id: Int, pid: pid_t, rect: CGRect))? {
        let all = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        let wins = all.compactMap { w -> (id: Int, pid: pid_t, rect: CGRect)? in
            guard (w[kCGWindowOwnerName as String] as? String)?.lowercased() == app.lowercased(),
                  (w[kCGWindowLayer as String] as? Int) == 0,
                  let id = w[kCGWindowNumber as String] as? Int, let pid = w[kCGWindowOwnerPID as String] as? pid_t,
                  let d = w[kCGWindowBounds as String] as? NSDictionary, let r = CGRect(dictionaryRepresentation: d as CFDictionary),
                  r.width > 50, r.height > 50 else { return nil }
            return (id, pid, r)
        }
        guard let win = wins.max(by: { $0.rect.width * $0.rect.height < $1.rect.width * $1.rect.height }) else {
            return nil
        }
        let file = NSTemporaryDirectory() + "noca-ocr-\(UUID().uuidString).png"
        defer { try? FileManager.default.removeItem(atPath: file) }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        p.arguments = ["-x", "-o", "-l\(win.id)", file]
        try p.run(); p.waitUntilExit()
        guard let src = CGImageSourceCreateWithURL(URL(fileURLWithPath: file) as CFURL, nil),
              let img = CGImageSourceCreateImageAtIndex(src, 0, nil) else { return nil }

        return (img, win)
    }

    /// The words visible in an app's window, for reading screens Accessibility can't describe. Empty without Screen Recording.
    static func read(_ app: String) -> [String] {
        guard CGPreflightScreenCaptureAccess(), let shot = try? capture(app) else { return [] }
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        try? VNImageRequestHandler(cgImage: shot.image).perform([request])
        return (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }
    }

    private static func find(_ label: String, _ app: String) throws -> String {
        guard let shot = try capture(app) else { return "I couldn’t see a window for \(app) on this desktop." }
        let img = shot.image, win = shot.window
        let want = label.trimmingCharacters(in: .whitespaces).lowercased()
        // Light-on-dark keys (Calculator) are missed on the raw image; an inverted 2x copy reads them. Boxes are normalized, so any copy maps back.
        let ci = CIImage(cgImage: img), ctx = CIContext()
        let boosted = ci.applyingFilter("CIColorInvert").transformed(by: CGAffineTransform(scaleX: 2, y: 2)).applyingFilter("CIColorControls", parameters: [kCIInputContrastKey: 1.6])
        var hits: [CGRect] = []
        for variant in [ctx.createCGImage(boosted, from: boosted.extent), img] {
            guard let im = variant else { continue }
            let req = VNRecognizeTextRequest()
            req.recognitionLevel = .accurate
            req.usesLanguageCorrection = false
            try VNImageRequestHandler(cgImage: im).perform([req])
            hits = (req.results ?? []).compactMap { o -> CGRect? in
                guard let t = o.topCandidates(1).first?.string.trimmingCharacters(in: .whitespaces).lowercased() else { return nil }
                return t == want ? o.boundingBox : nil
            }
            if !hits.isEmpty { break }
        }
        // Vision boxes are normalized with the origin at the bottom-left. Single keys (digits) sit on a keypad below any display.
        guard let box = want.count == 1 ? hits.min(by: { $0.midY < $1.midY }) : hits.max(by: { $0.midY < $1.midY }) else {
            return "I couldn’t find a control called \(label) in \(app)."
        }
        let pt = CGPoint(x: win.rect.minX + box.midX * win.rect.width, y: win.rect.minY + (1 - box.midY) * win.rect.height)
        // Hit-test inside the target app only, so windows on top of it do not matter, then press that element: works while the app stays in the background.
        var hit: AXUIElement?
        AXUIElementCopyElementAtPosition(AXUIElementCreateApplication(win.pid), Float(pt.x), Float(pt.y), &hit)
        var el = hit, pressed = false
        for _ in 0..<3 {
            guard let e = el else { break }
            var owner: pid_t = 0
            AXUIElementGetPid(e, &owner)
            guard owner == win.pid else { break }
            // Only press real buttons, and apply the block list to the element's own labels, not just the text we searched for.
            if Skills.isButton(e) {
                if Skills.isBlocked(e) { return "I won’t press that one for you. Do it yourself." }
                let r = AXUIElementPerformAction(e, kAXPressAction as CFString)
                // SwiftUI apps often report cannotComplete although the press went through.
                if r == .success || r == .cannotComplete { pressed = true }
                break
            }
            var parent: CFTypeRef?
            el = AXUIElementCopyAttributeValue(e, kAXParentAttribute as CFString, &parent) == .success ? (parent as! AXUIElement?) : nil
        }
        if !pressed { return "I found \(label) in \(app) but couldn’t press it without bringing the app forward." }
        return "Pressed \(label) in \(app) (found by reading the screen)."
    }
}
