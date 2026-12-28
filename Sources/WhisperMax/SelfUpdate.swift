import AppKit
import Security
import WhisperMaxCore

/// Installs new versions without the user doing anything: downloads the release zip, checks that
/// it is WhisperMax signed by the same developer, puts it where the running app is, and relaunches
/// at a quiet moment. Permissions and Open at Login carry over, since the path, bundle ID and
/// signing team stay the same.
enum SelfUpdate {
    enum Failure: Error { case notAllowedURL, download, unzip, notFound, badSignature, wrongVersion, needsNewerMacOS }

    /// Only this project's GitHub releases.
    static let releasePrefix = "https://github.com/maxko87/whispermax/releases/download/"

    /// WhisperMax, signed with this project's Developer ID. Hardcoded rather than read from the
    /// running app, so a test build can't widen it.
    static let requirement = "anchor apple generic and identifier \"com.maxkolysh.whispermax\" and certificate leaf[subject.OU] = \"PP5XXFQL56\""

    /// Whether the app can replace itself: a real .app (not one macOS is running from a temporary
    /// copy) in a folder this user can write to. Otherwise the menu links to the website instead.
    static func canReplace(_ app: URL = Bundle.main.bundleURL) -> Bool {
        guard app.pathExtension == "app", !app.path.contains("/AppTranslocation/") else { return false }
        let files = FileManager.default
        return files.isWritableFile(atPath: app.deletingLastPathComponent().path) && files.isWritableFile(atPath: app.path)
    }

    /// Downloads and checks a release. Returns the new app in a folder on the same disk as `target`,
    /// ready for `install`. `anyURL` is for the command-line test, which serves the zip locally.
    static func download(version: String, from address: String?, replacing target: URL = Bundle.main.bundleURL,
                         anyURL: Bool = false) async throws -> URL {
        guard let address, let url = URL(string: address), anyURL || address.hasPrefix(releasePrefix) else { throw Failure.notAllowedURL }
        let (zip, response) = try await URLSession.shared.download(from: url)
        if let http = response as? HTTPURLResponse, http.statusCode != 200 { throw Failure.download }
        let files = FileManager.default
        let staging = try files.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: target, create: true)
        guard run("/usr/bin/ditto", ["-x", "-k", zip.path, staging.path]) else { throw Failure.unzip }
        try? files.removeItem(at: zip)
        let app = staging.appendingPathComponent("WhisperMax.app")
        guard files.fileExists(atPath: app.path) else { throw Failure.notFound }
        try verify(app, version: version)
        // Downloaded by the app itself, already checked: no "downloaded from the internet" prompt.
        _ = run("/usr/bin/xattr", ["-dr", "com.apple.quarantine", app.path])
        return app
    }

    /// Intact, signed by this project, the version the website announced, and able to run here.
    static func verify(_ app: URL, version: String) throws {
        var code: SecStaticCode?
        var required: SecRequirement?
        guard SecStaticCodeCreateWithPath(app as CFURL, [], &code) == errSecSuccess, let code,
              SecRequirementCreateWithString(requirement as CFString, [], &required) == errSecSuccess, let required
        else { throw Failure.badSignature }
        let flags = SecCSFlags(rawValue: kSecCSCheckAllArchitectures | kSecCSStrictValidate | kSecCSCheckNestedCode)
        guard SecStaticCodeCheckValidityWithErrors(code, flags, required, nil) == errSecSuccess else { throw Failure.badSignature }
        let info = NSDictionary(contentsOf: app.appendingPathComponent("Contents/Info.plist"))
        guard info?["CFBundleShortVersionString"] as? String == version else { throw Failure.wrongVersion }
        guard VersionCompare.canRun(on: AppInfo.systemVersion, needing: info?["LSMinimumSystemVersion"] as? String) else { throw Failure.needsNewerMacOS }
    }

    /// Swaps the new app into place. The running copy keeps working until it quits.
    static func install(_ app: URL, over target: URL = Bundle.main.bundleURL) throws {
        _ = try FileManager.default.replaceItemAt(target, withItemAt: app)
        discard(app)
    }

    /// Clears away a downloaded app and the temporary folder around it.
    static func discard(_ app: URL) {
        try? FileManager.default.removeItem(at: app.deletingLastPathComponent())
    }

    /// Quits and opens the app again once this process is gone.
    static func relaunch() {
        let pid = ProcessInfo.processInfo.processIdentifier
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/bin/sh")
        task.arguments = ["-c", "while kill -0 \(pid) 2>/dev/null; do sleep 0.2; done; open \"$0\"", Bundle.main.bundlePath]
        try? task.run()
        NSApp.terminate(nil)
    }

    /// Seconds since the last key press, click or mouse move anywhere.
    static var idleSeconds: Double {
        CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: CGEventType(rawValue: ~0)!)
    }

    private static func run(_ tool: String, _ arguments: [String]) -> Bool {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: tool)
        task.arguments = arguments
        task.standardError = FileHandle.nullDevice
        guard (try? task.run()) != nil else { return false }
        task.waitUntilExit()
        return task.terminationStatus == 0
    }

    /// WhisperMax --update-test <version.json URL> <WhisperMax.app to update>
    /// The same download, checks and swap as the app, against a local copy, without relaunching.
    static func runTest() -> Never {
        let args = CommandLine.arguments
        guard let i = args.firstIndex(of: "--update-test"), i + 2 < args.count, let feed = URL(string: args[i + 1]) else {
            print("usage: WhisperMax --update-test <version.json URL> <WhisperMax.app>"); exit(2)
        }
        let target = URL(fileURLWithPath: args[i + 2])
        Task {
            do {
                let (data, _) = try await URLSession.shared.data(from: feed)
                let release = try JSONDecoder().decode(Updater.Release.self, from: data)
                let current = NSDictionary(contentsOf: target.appendingPathComponent("Contents/Info.plist"))?["CFBundleShortVersionString"] as? String ?? "0"
                guard release.isUpdate(to: current) else { print("nothing newer for macOS \(AppInfo.systemVersion): \(current)"); exit(0) }
                print("can replace: \(canReplace(target))")
                let app = try await download(version: release.version, from: release.url, replacing: target, anyURL: true)
                print("verified \(release.version)")
                try install(app, over: target)
                print("installed \(release.version) over \(current)")
                exit(0)
            } catch {
                print("refused: \(error)")
                exit(1)
            }
        }
        dispatchMain()
    }
}
