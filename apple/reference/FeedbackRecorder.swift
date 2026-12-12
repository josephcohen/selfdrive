// Recorded feedback (owner feedback on build 6): the app records its own screen and the
// owner's voice with ReplayKit while they use it, and they can draw on the screen or tap to
// point as they talk. On iPhone the controls and the drawing sit in a window of their own above
// everything, sheets included, and let touches through unless Draw is on; on the Mac they sit
// over the main window. When it stops, the video is made smaller, what was said is written out
// on the device, and the owner checks the text before sending. The video goes to a private
// bucket only its sender (and the runner, with its token, for actionable items) can read.
import AVFoundation
import Foundation
import Observation
import SelfDriveCore
import ReplayKit
import Speech
#if os(iOS)
import SwiftUI
import UIKit
#endif

@MainActor
@Observable
final class FeedbackRecorder {
    enum Phase: Equatable { case idle, starting, recording, finishing, review, sending }

    struct Stroke: Identifiable {
        let id = UUID()
        var points: [CGPoint]
        var ended: Date?
    }

    struct Tap: Identifiable {
        let id = UUID()
        let point: CGPoint
        let at: Date
    }

    private(set) var phase: Phase = .idle
    private(set) var startedAt: Date?
    /// Draw on: touches draw instead of reaching the app.
    var drawing = false
    private(set) var strokes: [Stroke] = []
    private(set) var taps: [Tap] = []
    /// Where the control bar is, in window coordinates, so its buttons always get touches.
    var controlFrame: CGRect = .zero
    var error: String?
    /// After stopping: the smaller video, how long it is, and the editable transcript.
    private(set) var video: URL?
    private(set) var duration: Double = 0
    var transcript = ""

    /// How long a finished stroke stays before it fades, and how long the fade takes.
    static let strokeHold: Double = 2.5
    static let strokeFade: Double = 0.8
    static let tapLife: Double = 0.7

    @ObservationIgnored private let service: FeedbackService?
    @ObservationIgnored private var lastTapTime: TimeInterval = 0
    /// Every stroke and tap with its time, painted into the video when it stops (FeedbackVideo).
    @ObservationIgnored private var marks = RecordingMarks()
    /// Called after a recording is sent (the Changelog reloads).
    @ObservationIgnored var onSent: (() async -> Void)?
    #if os(iOS)
    @ObservationIgnored private var window: OverlayWindow?
    /// Waiting for the app's scene to become active, to show the controls (the first recording).
    @ObservationIgnored private var sceneWait: NSObjectProtocol?
    #endif

    init(service: FeedbackService?) {
        self.service = service
    }

    var isActive: Bool { phase == .starting || phase == .recording }
    var showReview: Bool {
        get { phase == .review || phase == .sending }
        set { if !newValue, phase == .review { discard() } }
    }

    // MARK: Recording

    func start() {
        guard phase == .idle else { return }
        guard ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil else { return }
        let recorder = RPScreenRecorder.shared()
        guard recorder.isAvailable else {
            error = "Screen recording isn't available right now."
            return
        }
        error = nil
        phase = .starting
        strokes = []
        taps = []
        marks = RecordingMarks()
        drawing = false
        recorder.isMicrophoneEnabled = true
        recorder.startRecording { @Sendable [weak self] failure in
            let message = failure?.localizedDescription
            Task { @MainActor in self?.started(error: message) }
        }
    }

    private func started(error message: String?) {
        if let message {
            phase = .idle
            error = "Couldn't start recording: \(message)"
            return
        }
        phase = .recording
        startedAt = Date()
        #if os(iOS)
        showWindow()
        #endif
    }

    func stop() {
        guard phase == .recording else { return }
        phase = .finishing
        drawing = false
        #if os(iOS)
        marks.canvas = window?.bounds.size ?? .zero
        hideWindow()
        #endif
        let raw = FileManager.default.temporaryDirectory.appendingPathComponent("feedback-\(UUID().uuidString).mp4")
        RPScreenRecorder.shared().stopRecording(withOutput: raw) { @Sendable [weak self] failure in
            let message = failure?.localizedDescription
            Task { @MainActor in await self?.finish(raw: raw, error: message) }
        }
    }

    private func finish(raw: URL, error message: String?) async {
        if let message {
            phase = .idle
            error = "The recording didn't save: \(message)"
            return
        }
        let small = FileManager.default.temporaryDirectory.appendingPathComponent("feedback-\(UUID().uuidString)-small.mp4")
        // iPhone: the drawing window isn't in ReplayKit's video, so the marks are painted in. The
        // Mac draws over the main window, which is recorded as it is.
        #if os(iOS)
        let painted = marks
        #else
        let painted = RecordingMarks()
        #endif
        var made = await FeedbackVideo.export(raw, to: small, marks: painted)
        if !made {
            try? FileManager.default.removeItem(at: small)
            made = await Self.compress(raw, to: small)
        }
        let output = made ? small : raw
        if output != raw { try? FileManager.default.removeItem(at: raw) }
        duration = await Self.seconds(of: output)
        video = output
        transcript = await Self.transcribe(output, seconds: duration) ?? ""
        phase = .review
    }

    func discard() {
        if let video { try? FileManager.default.removeItem(at: video) }
        video = nil
        transcript = ""
        phase = .idle
    }

    /// Sends the video and the (edited) transcript. Returns true when it went.
    @discardableResult
    func send() async -> Bool {
        guard let service, let video, phase == .review else { return false }
        phase = .sending
        do {
            try await service.send(transcript, recording: video)
            error = nil
            discard()
            await onSent?()
            return true
        } catch {
            self.error = "Couldn't send the recording. Check your connection and try again."
            phase = .review
            return false
        }
    }

    // MARK: Drawing and pointing

    /// Seconds since the recording started.
    private var elapsed: Double { startedAt.map { Date().timeIntervalSince($0) } ?? 0 }

    func draw(to point: CGPoint) {
        if let last = strokes.indices.last, strokes[last].ended == nil {
            strokes[last].points.append(point)
            if !marks.lines.isEmpty {
                marks.lines[marks.lines.count - 1].points.append(point)
                marks.lines[marks.lines.count - 1].end = elapsed
            }
        } else {
            prune()
            strokes.append(Stroke(points: [point]))
            marks.lines.append(RecordingMarks.Line(points: [point], start: elapsed, end: elapsed))
        }
    }

    func endStroke() {
        if let last = strokes.indices.last, strokes[last].ended == nil { strokes[last].ended = Date() }
        if !marks.lines.isEmpty { marks.lines[marks.lines.count - 1].end = elapsed }
    }

    func clear() {
        strokes = []
        taps = []
        let now = elapsed
        for i in marks.lines.indices where marks.lines[i].clearedAt == nil { marks.lines[i].clearedAt = now }
    }

    /// A touch that went through to the app: a ring where it landed, so the video shows it.
    func tapped(at point: CGPoint, time: TimeInterval) {
        guard time != lastTapTime else { return }
        lastTapTime = time
        prune()
        taps.append(Tap(point: point, at: Date()))
        marks.touches.append(RecordingMarks.Touch(point: point, at: elapsed))
    }

    private func prune() {
        let now = Date()
        strokes.removeAll { s in s.ended.map { now.timeIntervalSince($0) > Self.strokeHold + Self.strokeFade } ?? false }
        taps.removeAll { now.timeIntervalSince($0.at) > Self.tapLife }
    }

    // MARK: Files

    /// Medium quality MP4: a minute of screen is a few megabytes instead of tens.
    nonisolated static func compress(_ input: URL, to output: URL) async -> Bool {
        let asset = AVURLAsset(url: input)
        guard let session = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetMediumQuality) else { return false }
        do {
            try await session.export(to: output, as: .mp4)
            return true
        } catch {
            return false
        }
    }

    nonisolated static func seconds(of url: URL) async -> Double {
        let asset = AVURLAsset(url: url)
        guard let time = try? await asset.load(.duration) else { return 0 }
        return time.seconds.isFinite ? time.seconds : 0
    }

    /// What was said, written out on this device. nil when it can't be (no permission, no
    /// on-device model for the language, no speech). SpeechAnalyzer's long-form transcriber first
    /// (owner, build 21: the old recognizer's transcripts were poor); the old recognizer if the
    /// new one can't run (an unsupported language, or its model couldn't be installed).
    nonisolated static func transcribe(_ url: URL, seconds: Double) async -> String? {
        guard await SpeechCapture.authorized() else { return nil }
        if let text = await longForm(url) { return text }
        return await recognize(url, seconds: seconds)
    }

    /// iOS 26 / macOS 26 on-device transcription, made for long, natural speech.
    nonisolated static func longForm(_ url: URL) async -> String? {
        guard let locale = await SpeechTranscriber.supportedLocale(equivalentTo: Locale.current) else { return nil }
        let transcriber = SpeechTranscriber(locale: locale, transcriptionOptions: [], reportingOptions: [], attributeOptions: [])
        let audio = FileManager.default.temporaryDirectory.appendingPathComponent("feedback-\(UUID().uuidString).m4a")
        defer { try? FileManager.default.removeItem(at: audio) }
        do {
            if let install = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) {
                try await install.downloadAndInstall()
            }
            // The audio track on its own, as a file AVAudioFile reads.
            guard let export = AVAssetExportSession(asset: AVURLAsset(url: url), presetName: AVAssetExportPresetAppleM4A) else { return nil }
            try await export.export(to: audio, as: .m4a)
            let file = try AVAudioFile(forReading: audio)
            let analyzer = SpeechAnalyzer(modules: [transcriber])
            async let heard: String = transcriber.results.reduce(into: "") { text, result in
                text += String(result.text.characters)
            }
            if let end = try await analyzer.analyzeSequence(from: file) {
                try await analyzer.finalizeAndFinish(through: end)
            } else {
                await analyzer.cancelAndFinishNow()
            }
            let text = try await heard.trimmingCharacters(in: .whitespacesAndNewlines)
            return text.isEmpty ? nil : text
        } catch {
            return nil
        }
    }

    /// The older recognizer (SFSpeechRecognizer), on-device only.
    nonisolated static func recognize(_ url: URL, seconds: Double) async -> String? {
        guard
              let recognizer = SFSpeechRecognizer(), recognizer.isAvailable, recognizer.supportsOnDeviceRecognition
        else { return nil }
        let request = SFSpeechURLRecognitionRequest(url: url)
        request.requiresOnDeviceRecognition = true
        request.shouldReportPartialResults = false
        request.addsPunctuation = true
        let once = ResumeOnce()
        // Never wait forever: a recording with no speech may get no final result.
        let limit = max(30, seconds * 1.5)
        let timeout = Task {
            try? await Task.sleep(for: .seconds(limit))
            once.resume(nil)
        }
        let text = await withCheckedContinuation { (continuation: CheckedContinuation<String?, Never>) in
            once.set(continuation)
            once.task = recognizer.recognitionTask(with: request) { @Sendable result, error in
                if let result, result.isFinal {
                    once.resume(result.bestTranscription.formattedString)
                } else if error != nil {
                    once.resume(nil)
                }
            }
        }
        timeout.cancel()
        return text
    }
}

/// Resumes a continuation exactly once, whichever callback gets there first.
private final class ResumeOnce: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<String?, Never>?
    /// The recognition task, kept alive until it finishes.
    var task: AnyObject?

    func set(_ c: CheckedContinuation<String?, Never>) {
        lock.lock()
        continuation = c
        lock.unlock()
    }

    func resume(_ value: String?) {
        lock.lock()
        let c = continuation
        continuation = nil
        let running = task as? SFSpeechRecognitionTask
        task = nil
        lock.unlock()
        if value == nil { running?.cancel() }
        c?.resume(returning: value)
    }
}

#if os(iOS)
// MARK: The iPhone overlay window

extension FeedbackRecorder {
    fileprivate func showWindow() {
        guard window == nil else { return }
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let states: [SceneChoice.State] = scenes.map {
            switch $0.activationState {
            case .foregroundActive: .active
            case .foregroundInactive: .inactive
            default: .other
            }
        }
        // The first recording starts while "Allow screen recording?" is still going away, so the
        // scene can be inactive; with none in the foreground, show the controls once one is.
        guard let index = SceneChoice.best(states) else {
            waitForScene()
            return
        }
        let scene = scenes[index]
        let overlay = OverlayWindow(windowScene: scene)
        overlay.recorder = self
        overlay.windowLevel = .alert + 1
        overlay.backgroundColor = .clear
        let host = UIHostingController(rootView: RecorderOverlay().environment(self).tint(Color.accentColor))
        host.view.backgroundColor = .clear
        overlay.rootViewController = host
        overlay.isHidden = false
        window = overlay
    }

    fileprivate func hideWindow() {
        stopWaitingForScene()
        window?.isHidden = true
        window = nil
    }

    private func waitForScene() {
        guard sceneWait == nil else { return }
        sceneWait = NotificationCenter.default.addObserver(forName: UIScene.didActivateNotification, object: nil,
                                                           queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.stopWaitingForScene()
                if self.phase == .recording { self.showWindow() }
            }
        }
    }

    private func stopWaitingForScene() {
        if let sceneWait { NotificationCenter.default.removeObserver(sceneWait) }
        sceneWait = nil
    }
}

/// Lets touches through to the app below, except on the control bar or while drawing.
final class OverlayWindow: UIWindow {
    weak var recorder: FeedbackRecorder?

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        let hit = super.hitTest(point, with: event)
        guard let recorder else { return nil }
        if recorder.drawing || recorder.controlFrame.contains(point) { return hit }
        if let event, event.type == .touches { recorder.tapped(at: point, time: event.timestamp) }
        return nil
    }
}
#endif
