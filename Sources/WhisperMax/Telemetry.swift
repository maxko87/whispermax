import Foundation

/// Anonymous usage counts, so we can see how many people install WhisperMax and use it each day.
///
/// Two events go to PostHog: "installed" once, on the first launch of a version that has this, and
/// "active" at most once a day, after the first dictation of that day. Each carries a random install
/// ID made on this Mac plus the app version, macOS version, chip, model, language and which build
/// (website or App Store). Never audio, text, the vocabulary list or anything typed. Users can turn
/// it off in Settings. Debug builds and builds outside an app never send.
@MainActor
final class Telemetry {
    static let shared = Telemetry()

    /// Project API key of the WhisperMax project in PostHog. These keys can only send events, which
    /// is why they're meant to ship inside apps. Empty means nothing is sent.
    private static let apiKey = "phc_wYtVzVkwATgxXtniWWJyPXchdeBZPATEEg5PkPjABNJU"
    private static let endpoint = URL(string: "https://us.i.posthog.com/i/v0/e/")!

    private let d = UserDefaults.standard
    private var inFlight: Set<String> = []
#if DEBUG
    /// Set by `--telemetry-test` to send from a debug build.
    var allowInDebug = false
#endif

    private var allowed: Bool {
        guard !Self.apiKey.isEmpty, AppSettings.shared.shareUsageStats else { return false }
#if DEBUG
        return allowInDebug
#else
        // Not a real install: the bare program from `swift build`, outside an app.
        return Bundle.main.bundleIdentifier != nil
#endif
    }

    /// Random, made on this Mac, and not derived from anything about it or its user.
    private var installID: String {
        if let id = d.string(forKey: "telemetryInstallID") { return id }
        let id = UUID().uuidString
        d.set(id, forKey: "telemetryInstallID")
        return id
    }

    /// `newInstall` is false for people who had WhisperMax before this version.
    func launched(newInstall: Bool) {
        guard !d.bool(forKey: "telemetryInstalledSent") else { return }
        send("installed", extra: ["new_install": newInstall]) { [d] in d.set(true, forKey: "telemetryInstalledSent") }
    }

    func dictated() {
        let today = Self.dayFormatter.string(from: Date())
        guard d.string(forKey: "telemetryActiveDay") != today else { return }
        send("active") { [d] in d.set(today, forKey: "telemetryActiveDay") }
    }

    private static let dayFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    /// Sends `event` and runs `sent` once PostHog accepted it. Failures are dropped; the next
    /// launch or dictation tries again.
    func send(_ event: String, extra: [String: Any] = [:], sent: @escaping @MainActor () -> Void = {}) {
        guard allowed, !inFlight.contains(event) else { return }
        let settings = AppSettings.shared
        let os = ProcessInfo.processInfo.operatingSystemVersion
        var properties: [String: Any] = [
            "app_version": AppInfo.version,
            "os_version": "\(os.majorVersion).\(os.minorVersion)",
            "chip": AppInfo.chipName,
            "distribution": Distribution.isAppStore ? "app_store" : "website",
            "model": settings.modelID,
            "language": settings.language.isEmpty ? "auto" : settings.language,
            // No person profiles and no location lookup: just counts per install.
            "$process_person_profile": false,
            "$geoip_disable": true,
            "$lib": "whispermax-mac",
        ]
        properties.merge(extra) { _, new in new }
        let body: [String: Any] = [
            "api_key": Self.apiKey,
            "event": event,
            "distinct_id": installID,
            "properties": properties,
            "timestamp": ISO8601DateFormatter().string(from: Date()),
        ]
        guard let data = try? JSONSerialization.data(withJSONObject: body) else { return }
        var request = URLRequest(url: Self.endpoint, timeoutInterval: 20)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = data
        inFlight.insert(event)
        URLSession.shared.dataTask(with: request) { _, response, error in
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            Task { @MainActor in
                Telemetry.shared.inFlight.remove(event)
                if (200..<300).contains(status) {
                    sent()
                } else {
                    NSLog("WhisperMax: usage count \(event) not sent (\(error?.localizedDescription ?? "HTTP \(status)"))")
                }
            }
        }.resume()
    }

#if DEBUG
    /// For `--telemetry-test`: whether a key is set yet.
    static var hasKey: Bool { !apiKey.isEmpty }
#endif
}
