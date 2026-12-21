import AppKit

/// Types into a named app's text field through Accessibility, so the app can stay in the background.
/// Never into password fields.
enum Typing {
    static func insert(_ text: String, in app: String) async throws -> String {
        guard AXIsProcessTrusted() else {
            throw Skills.needs(.accessibility, "Switch NOCA Mac on under Accessibility in the Settings window I just opened, then quit and reopen NOCA Mac so macOS applies it, and ask again.")
        }
        guard let run = NSWorkspace.shared.runningApplications.first(where: { $0.localizedName?.lowercased() == app.lowercased() }) else {
            return "\(app) isn’t open. Open it first."
        }
        let root = AXUIElementCreateApplication(run.processIdentifier)
        func str(_ e: AXUIElement, _ a: String) -> String {
            var v: CFTypeRef?
            return AXUIElementCopyAttributeValue(e, a as CFString, &v) == .success ? (v as? String ?? "") : ""
        }
        func isText(_ e: AXUIElement) -> Bool { ["AXTextArea", "AXTextField", "AXComboBox"].contains(str(e, kAXRoleAttribute)) }
        func isSecure(_ e: AXUIElement) -> Bool { str(e, kAXSubroleAttribute) == "AXSecureTextField" }
        var focused: CFTypeRef?
        var target: AXUIElement?
        if AXUIElementCopyAttributeValue(root, kAXFocusedUIElementAttribute as CFString, &focused) == .success, let f = focused, isText(f as! AXUIElement) { target = (f as! AXUIElement) }
        if target == nil {
            // No focused field: take the first text field or text area in the window.
            var win: CFTypeRef?
            if AXUIElementCopyAttributeValue(root, kAXFocusedWindowAttribute as CFString, &win) != .success { AXUIElementCopyAttributeValue(root, kAXMainWindowAttribute as CFString, &win) }
            var queue = [AXUIElement](); if let w = win { queue.append(w as! AXUIElement) }
            var seen = 0
            while !queue.isEmpty, seen < 800, target == nil {
                let e = queue.removeFirst(); seen += 1
                if isText(e) && !isSecure(e) { target = e; break }
                var kids: CFTypeRef?
                if AXUIElementCopyAttributeValue(e, kAXChildrenAttribute as CFString, &kids) == .success, let k = kids as? [AXUIElement] { queue += k }
            }
        }
        guard let field = target else { return "I couldn’t find a text field in \(app). Click where you want the text, then ask again." }
        if isSecure(field) { return "That is a password field. Type it yourself." }
        AXUIElementSetAttributeValue(field, kAXFocusedAttribute as CFString, kCFBooleanTrue)
        if AXUIElementSetAttributeValue(field, kAXSelectedTextAttribute as CFString, text as CFString) != .success {
            var old: CFTypeRef?
            AXUIElementCopyAttributeValue(field, kAXValueAttribute as CFString, &old)
            guard AXUIElementSetAttributeValue(field, kAXValueAttribute as CFString, ((old as? String) ?? "") + text as CFString) == .success else {
                return "\(app) wouldn’t let me type there."
            }
        }
        return "Typed it in \(app)."
    }
}
