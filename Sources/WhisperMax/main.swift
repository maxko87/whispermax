import AppKit

// Headless mode for testing the speech pipeline: WhisperMax --transcribe file.wav [--model id]
if CommandLine.arguments.contains("--transcribe") || CommandLine.arguments.contains("--simulate-switch")
    || CommandLine.arguments.contains("--telemetry-test") || CommandLine.arguments.contains("--polish-texts") {
    CLI.run()
}
if CommandLine.arguments.contains("--selftest-keys") {
    exit(KeySelfTest.run() ? 0 : 1)
}
if CommandLine.arguments.contains("--update-test") {
    SelfUpdate.runTest()
}
if CommandLine.arguments.contains("--mic-test") {
    MicTest.run()
}

MainActor.assumeIsolated {
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    app.setActivationPolicy(.accessory)
    withExtendedLifetime(delegate) { app.run() }
}
