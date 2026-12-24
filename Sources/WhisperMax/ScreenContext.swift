import AppKit
import ApplicationServices
import WhisperMaxCore

/// Reads the text around the cursor in the app being dictated into, through the Accessibility
/// permission WhisperMax already has for typing, and picks the names and rare terms in it (see
/// `ContextTerms`). Nothing read here is stored or leaves the Mac; it lives for one dictation.
enum ScreenContext {
    /// Apps whose text is nobody's business, even on this Mac.
    private static let skipped: Set<String> = [
        "com.1password.1password", "com.agilebits.onepassword7", "com.bitwarden.desktop",
        "com.apple.keychainaccess", "com.apple.Passwords", "com.lastpass.LastPass",
    ]

    /// The terms near the cursor, or [] when there is no readable text field. Never blocks for long:
    /// each question to the other app gives up after 0.1 s.
    struct Field {
        let title: String, before: String, after: String
        var terms: [String] {
            guard let words = MadeUpWords.bundled else { return [] }
            return ContextTerms.pick(title: title, before: before, after: after, isEveryday: words.isEveryday)
        }
    }

    /// The window title and the text on each side of the cursor in `app`'s focused text field.
    static func field(in app: NSRunningApplication) -> Field? {
        guard AXIsProcessTrusted(), let field = focusedField(of: app) else { return nil }
        return Field(title: field.title, before: field.before, after: field.after)
    }

    private static func focusedField(of app: NSRunningApplication) -> (title: String, before: String, after: String)? {
        guard app.processIdentifier != getpid(),
              !skipped.contains(app.bundleIdentifier ?? "") else { return nil }
        let owner = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(owner, 0.1)
        let title = (value(of: kAXFocusedWindowAttribute, in: owner) as AXUIElement?).flatMap { value(of: kAXTitleAttribute, in: $0) as String? } ?? ""
        guard let field: AXUIElement = value(of: kAXFocusedUIElementAttribute, in: owner) else { return title.isEmpty ? nil : (title, "", "") }
        AXUIElementSetMessagingTimeout(field, 0.1)
        // Password fields, and anything that says it is one.
        let role: String = value(of: kAXRoleAttribute, in: field) ?? ""
        let subrole: String = value(of: kAXSubroleAttribute, in: field) ?? ""
        if subrole == kAXSecureTextFieldSubrole as String || role == "AXSecureTextField" { return nil }
        guard let text: String = value(of: kAXValueAttribute, in: field), !text.isEmpty else { return (title, "", "") }
        let ns = text as NSString
        // Where the cursor is, or the end when the app doesn't say.
        var cursor = ns.length
        if let raw: AXValue = value(of: kAXSelectedTextRangeAttribute, in: field) {
            var range = CFRange()
            if AXValueGetValue(raw, .cfRange, &range), range.location >= 0, range.location <= ns.length { cursor = range.location }
        }
        let start = max(0, cursor - 3_000), end = min(ns.length, cursor + 1_000)
        return (title, ns.substring(with: NSRange(location: start, length: cursor - start)),
                ns.substring(with: NSRange(location: cursor, length: end - cursor)))
    }

    private static func value<T>(of attribute: String, in element: AXUIElement) -> T? {
        var result: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &result) == .success, let result else { return nil }
        if T.self == AXUIElement.self, CFGetTypeID(result) == AXUIElementGetTypeID() { return (result as! T) }
        if T.self == AXValue.self, CFGetTypeID(result) == AXValueGetTypeID() { return (result as! T) }
        return result as? T
    }
}
