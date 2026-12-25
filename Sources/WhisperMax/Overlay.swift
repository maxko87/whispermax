import AppKit
import Combine
import SwiftUI

/// What the floating pill at the bottom of the screen shows.
final class OverlayModel: ObservableObject {
    enum Mode: Equatable {
        case hidden
        case listening(handsFree: Bool)
        case transcribing
        /// The recording was just cancelled, with buttons to undo that or to close the offer.
        case cancelled
        case message(String)
    }

    @Published var mode: Mode = .hidden
    /// On its own, because it changes 30 times a second while the rest of the pill stays the same.
    let waveform = WaveformModel()

    var onStop: (() -> Void)?
    var onCancel: (() -> Void)?
    var onUndo: (() -> Void)?
    var onDismissUndo: (() -> Void)?

    func push(level: Float) { waveform.levels = waveform.levels.dropFirst() + [level] }
    func resetLevels() { waveform.levels = Array(repeating: 0, count: waveform.levels.count) }
}

/// The words shown above the pill while the user talks ("Show words as you speak").
final class LiveTextModel: ObservableObject {
    @Published var text = ""
    /// The text's width: as wide as one line of it, up to the widest the box gets.
    @Published var width: CGFloat = 0
}

/// The last loudness values, oldest first, each 0...1.
final class WaveformModel: ObservableObject {
    @Published var levels: [Float] = Array(repeating: 0, count: 14)
}

/// A small non-activating panel that never steals focus from the app you're typing in.
final class OverlayController {
    /// A message gets a wider panel than the recording pill, so a whole sentence fits.
    static func size(for mode: OverlayModel.Mode) -> NSSize {
        if case .message = mode { return NSSize(width: 380, height: 56) }
        return NSSize(width: 220, height: 56)
    }

    let model = OverlayModel()
    let liveText = LiveTextModel()
    private let panel: NSPanel
    /// The live text sits in a panel of its own above the pill, which never takes clicks: the pill's
    /// panel takes them while it shows buttons, and a bigger one would catch clicks meant for the Dock.
    private let textPanel: NSPanel
    private var hideWorkItem: DispatchWorkItem?

    static let liveTextSize = NSSize(width: 480, height: 90)
    /// The live text box shows at most this many lines; older words drop off the top.
    static let liveTextLines = 3
    static let liveTextFont = NSFont.systemFont(ofSize: 13)
    /// The widest the text inside the box gets.
    static let liveTextWidth: CGFloat = 432

    init() {
        panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 220, height: 56),
                        styleMask: [.borderless, .nonactivatingPanel],
                        backing: .buffered, defer: true)
        panel.isFloatingPanel = true
        panel.level = .statusBar
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.ignoresMouseEvents = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        let host = NSHostingView(rootView: OverlayView(model: model))
        host.frame = panel.contentRect(forFrameRect: panel.frame)
        panel.contentView = host

        textPanel = NSPanel(contentRect: NSRect(origin: .zero, size: Self.liveTextSize),
                            styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: true)
        textPanel.isFloatingPanel = true
        textPanel.level = .statusBar
        textPanel.backgroundColor = .clear
        textPanel.isOpaque = false
        textPanel.hasShadow = false
        textPanel.hidesOnDeactivate = false
        textPanel.ignoresMouseEvents = true
        textPanel.collectionBehavior = panel.collectionBehavior
        let textHost = NSHostingView(rootView: LiveTextView(model: liveText))
        textHost.frame = textPanel.contentRect(forFrameRect: textPanel.frame)
        textPanel.contentView = textHost
    }

    /// Shows `text` above the pill, newest words last, while it is listening or finishing up.
    func showLiveText(_ text: String) {
        switch model.mode {
        case .listening, .transcribing: break
        default: return
        }
        guard Self.layOut(text, in: liveText) else { return hideLiveText() }
        if !textPanel.isVisible {
            positionText()
            textPanel.orderFrontRegardless()
        }
    }

    func hideLiveText() {
        guard textPanel.isVisible || !liveText.text.isEmpty else { return }
        liveText.text = ""
        textPanel.orderOut(nil)
    }

    /// Puts the end of `text` that fits into `model`, with its width. False if there is nothing to show.
    @discardableResult
    static func layOut(_ text: String, in model: LiveTextModel) -> Bool {
        let fitted = fitted(text)
        guard !fitted.isEmpty else { return false }
        guard model.text != fitted else { return true }
        let oneLine = (fitted as NSString).size(withAttributes: [.font: liveTextFont]).width
        model.width = min(liveTextWidth, ceil(oneLine) + 4)
        model.text = fitted
        return true
    }

    /// The end of `text` that fits in the box: whole words, at most `liveTextLines` lines.
    static func fitted(_ text: String) -> String {
        let words = text.split(separator: " ", omittingEmptySubsequences: true)
        let lineHeight = liveTextFont.ascender - liveTextFont.descender + liveTextFont.leading
        func fits(from start: Int) -> Bool {
            let candidate = (start > 0 ? "…" : "") + words[start...].joined(separator: " ")
            let height = (candidate as NSString).boundingRect(
                with: NSSize(width: liveTextWidth - 6, height: .greatestFiniteMagnitude),
                options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: [.font: liveTextFont]).height
            return (height / lineHeight).rounded() <= CGFloat(liveTextLines)
        }
        guard !words.isEmpty else { return "" }
        // The fewest words to drop from the front.
        var low = 0, high = words.count - 1
        while low < high {
            let mid = (low + high) / 2
            if fits(from: mid) { high = mid } else { low = mid + 1 }
        }
        return (low > 0 ? "…" : "") + words[low...].joined(separator: " ")
    }

    func show(_ mode: OverlayModel.Mode) {
        hideWorkItem?.cancel()
        switch (model.mode, mode) {
        case (.listening, .listening), (.listening, .transcribing), (.transcribing, .transcribing): break
        // A new recording, a message or the Undo offer: the words of the last one go.
        default: hideLiveText()
        }
        if case .listening = model.mode, case .listening = mode {} else if case .listening = mode { model.resetLevels() }
        // Appearing, and turning into the hands-free pill on a double tap, are quick, so the pill is
        // on screen within a frame or two of the key press. Other changes keep the softer spring.
        var quick = model.mode == .hidden
        if case .listening = model.mode, case .listening = mode { quick = true }
        withAnimation(quick ? .easeOut(duration: 0.08) : .spring(response: 0.28, dampingFraction: 0.8)) { model.mode = mode }
        // Only the states with buttons take clicks.
        panel.ignoresMouseEvents = mode != .listening(handsFree: true) && mode != .cancelled
        let size = Self.size(for: mode)
        if panel.frame.size != size { panel.setContentSize(size) }
        position()
        panel.orderFrontRegardless()
        if case .message = mode {
            let item = DispatchWorkItem { [weak self] in self?.hide() }
            hideWorkItem = item
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.5, execute: item)
        }
    }

    func hide(animated: Bool = true) {
        hideWorkItem?.cancel()
        hideLiveText()
        guard animated else {
            model.mode = .hidden
            panel.orderOut(nil)
            return
        }
        withAnimation(.easeOut(duration: 0.15)) { model.mode = .hidden }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak self] in
            guard let self, self.model.mode == .hidden else { return }
            self.panel.orderOut(nil)
        }
    }

    private func position() {
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main
        guard let frame = screen?.visibleFrame else { return }
        let size = panel.frame.size
        panel.setFrameOrigin(NSPoint(x: frame.midX - size.width / 2, y: frame.minY + 18))
        if textPanel.isVisible { positionText() }
    }

    /// Just above the pill, on the same screen.
    private func positionText() {
        let pill = panel.frame
        let size = textPanel.frame.size
        // The pill is 36 points tall in the middle of its 56 point panel.
        textPanel.setFrameOrigin(NSPoint(x: pill.midX - size.width / 2, y: pill.minY + 46 + 6))
    }
}

/// The live text box: dark like the pill, as wide as its words, growing upward to three lines.
struct LiveTextView: View {
    @ObservedObject var model: LiveTextModel

    var body: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 0)
            if !model.text.isEmpty {
                Text(model.text)
                    .font(Font(OverlayController.liveTextFont))
                    .foregroundStyle(.white.opacity(0.94))
                    .lineLimit(OverlayController.liveTextLines)
                    .multilineTextAlignment(.leading)
                    .frame(width: model.width, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 9)
                    .background(
                        RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.black.opacity(0.86))
                            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color.white.opacity(0.16), lineWidth: 0.5))
                    )
                    .shadow(color: .black.opacity(0.28), radius: 8, y: 3)
            }
        }
        .padding(.bottom, 2)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct OverlayView: View {
    @ObservedObject var model: OverlayModel
    /// Drawn into a picture (--render-overlays), where only pure SwiftUI views show up.
    var asPicture = false

    var body: some View {
        ZStack {
            switch model.mode {
            case .hidden:
                Color.clear
            case .listening(let handsFree):
                pill {
                    HStack(spacing: 8) {
                        if handsFree {
                            circleButton(systemName: "xmark", tint: .white.opacity(0.18), help: "Cancel (Esc)") { model.onCancel?() }
                        }
                        Group {
                            if asPicture { WaveformPicture(levels: model.waveform.levels) } else { Waveform(model: model.waveform) }
                        }
                        .frame(width: handsFree ? 84 : 76, height: 22)
                        if handsFree {
                            circleButton(systemName: "stop.fill", tint: Color(red: 0.95, green: 0.27, blue: 0.3), help: "Finish") { model.onStop?() }
                        }
                    }
                    .padding(.horizontal, handsFree ? 6 : 14)
                }
            case .transcribing:
                pill {
                    ThinkingDots()
                        .frame(width: 44, height: 22)
                        .padding(.horizontal, 14)
                }
            case .cancelled:
                pill {
                    HStack(spacing: 8) {
                        label("Cancelled")
                            .padding(.trailing, 2)
                        Button { model.onUndo?() } label: {
                            label("Undo")
                                .padding(.horizontal, 10)
                                .frame(height: 24)
                                .background(Capsule().fill(.white.opacity(0.22)))
                        }
                        .buttonStyle(.plain)
                        .help("Bring this dictation back")
                        // On the right: the recording pill's X is on the left, so a double click on
                        // that one can't close this too.
                        circleButton(systemName: "xmark", tint: .white.opacity(0.18), help: "Close (Esc)") { model.onDismissUndo?() }
                    }
                    .padding(.leading, 14)
                    .padding(.trailing, 6)
                }
            case .message(let text):
                pill {
                    label(text)
                        .padding(.horizontal, 14)
                }
            }
        }
        // Fills the panel, which OverlayController sizes for what is being shown.
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func label(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(.white)
            .lineLimit(1)
            .fixedSize()
    }

    private func pill<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        content()
            .frame(height: 36)
            .background(
                Capsule().fill(Color.black.opacity(0.86))
                    .overlay(Capsule().strokeBorder(Color.white.opacity(0.16), lineWidth: 0.5))
            )
            .shadow(color: .black.opacity(0.28), radius: 8, y: 3)
            .transition(.scale(scale: 0.94).combined(with: .opacity))
    }

    private func circleButton(systemName: String, tint: Color, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 9, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 24, height: 24)
                .background(Circle().fill(tint))
        }
        .buttonStyle(.plain)
        .help(help)
    }
}

/// Where each bar of the waveform goes.
private func waveformBars(_ levels: [Float], in size: CGSize) -> [CGRect] {
    let count = CGFloat(levels.count)
    let spacing: CGFloat = 2.5
    let width = max(2, (size.width - spacing * (count - 1)) / count)
    return levels.enumerated().map { i, level in
        // Taper the ends so it reads as a waveform rather than a meter.
        let taper = 1 - abs(CGFloat(i) - (count - 1) / 2) / count * 0.9
        let height = max(3, CGFloat(level) * size.height * taper)
        return CGRect(x: CGFloat(i) * (width + spacing), y: (size.height - height) / 2, width: width, height: height)
    }
}

/// The moving waveform. Core Animation glides the bars from one level to the next, outside this
/// process. Animated SwiftUI views would be laid out and drawn here again for every frame, which took
/// about a sixth of a processor core for as long as a recording ran.
struct Waveform: NSViewRepresentable {
    let model: WaveformModel

    func makeNSView(context: Context) -> WaveformView { WaveformView(model: model) }
    func updateNSView(_ view: WaveformView, context: Context) {}
}

final class WaveformView: NSView {
    private let model: WaveformModel
    private let bars: [CALayer]
    private var changes: AnyCancellable?

    init(model: WaveformModel) {
        self.model = model
        bars = model.levels.map { _ in CALayer() }
        super.init(frame: .zero)
        wantsLayer = true
        for bar in bars {
            bar.backgroundColor = CGColor(gray: 1, alpha: 0.92)
            layer?.addSublayer(bar)
        }
        changes = model.$levels.sink { [weak self] in self?.show($0, animated: true) }
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func layout() {
        super.layout()
        show(model.levels, animated: false)
    }

    private func show(_ levels: [Float], animated: Bool) {
        CATransaction.begin()
        CATransaction.setDisableActions(!animated)
        CATransaction.setAnimationDuration(0.06)
        CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: .linear))
        for (bar, frame) in zip(bars, waveformBars(levels, in: bounds.size)) {
            bar.cornerRadius = min(frame.width, frame.height) / 2
            bar.position = CGPoint(x: frame.midX, y: frame.midY)
            bar.bounds.size = frame.size
        }
        CATransaction.commit()
    }
}

/// The same bars standing still, for pictures of the pill.
private struct WaveformPicture: View {
    let levels: [Float]

    var body: some View {
        Canvas { context, size in
            for bar in waveformBars(levels, in: size) {
                context.fill(Capsule().path(in: bar), with: .color(.white.opacity(0.92)))
            }
        }
    }
}

struct ThinkingDots: View {
    @State private var phase = 0.0

    var body: some View {
        TimelineView(.animation) { context in
            let t = context.date.timeIntervalSinceReferenceDate
            HStack(spacing: 5) {
                ForEach(0..<3) { i in
                    let wave = (sin(t * 6 - Double(i) * 0.8) + 1) / 2
                    Circle()
                        .fill(Color.white.opacity(0.35 + 0.6 * wave))
                        .frame(width: 6, height: 6)
                        .offset(y: -3 * wave)
                }
            }
        }
    }
}
