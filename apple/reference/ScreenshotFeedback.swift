// Screenshot feedback (owner request, 2026-12-01: "take a screenshot, draw on it, record my voice
// anywhere in the app to give feedback"). The app captures its own window, the owner draws on it
// and may talk over it, and it is sent as a short video: the marked-up screenshot as its picture
// and the voice as its sound. A video because recorded feedback already travels that way (the
// private feedback bucket, the runner's `queue.sh media`), so nothing on the server changes.
//
// Ways in: a system screenshot taken in the app (iPhone) offers it in a banner; the … menu; the
// Back Tap "Give Feedback" shortcut; ⌘⇧2 on the Mac. On iPhone the editor sits in a window of its
// own above everything, sheets included, like the screen recorder's controls.
import AVFoundation
import CoreGraphics
import Foundation
import Observation
import SwiftUI
#if os(iOS)
import UIKit
#else
import AppKit
#endif

@MainActor
@Observable
final class ScreenshotFeedback {
    enum Phase: Equatable { case idle, offering, editing, sending }

    private(set) var phase: Phase = .idle
    /// The captured screen.
    private(set) var image: CGImage?
    /// Strokes in the image's own unit square (0…1 on both axes), so they survive any layout.
    private(set) var strokes: [[CGPoint]] = []
    /// What to send with it: typed, or written out from the voice note.
    var note = ""
    private(set) var recording = false
    private(set) var transcribing = false
    /// The voice note, once recorded, and how long it is.
    private(set) var voice: URL?
    private(set) var voiceSeconds: Double = 0
    var error: String?

    @ObservationIgnored private let service: FeedbackService?
    @ObservationIgnored private var recorder: AVAudioRecorder?
    @ObservationIgnored private var offerTimeout: Task<Void, Never>?
    /// Called after a screenshot is sent (the Changelog reloads).
    @ObservationIgnored var onSent: (() async -> Void)?
    #if os(iOS)
    @ObservationIgnored private var window: UIWindow?
    #else
    @ObservationIgnored private var window: NSWindow?
    #endif

    init(service: FeedbackService?) {
        self.service = service
    }

    // MARK: Ways in

    /// Captures the screen now and opens the editor. From a menu, after a moment, so the menu
    /// itself is gone from the picture.
    func start(after delay: Duration = .milliseconds(350)) {
        guard phase == .idle || phase == .offering else { return }
        offerTimeout?.cancel()
        Task {
            if phase == .idle { try? await Task.sleep(for: delay) }
            if phase == .idle || image == nil { image = Self.captureScreen() }
            guard image != nil else {
                error = "The screen couldn't be captured."
                return
            }
            strokes = []
            note = ""
            error = nil
            phase = .editing
            showWindow()
        }
    }

    /// A system screenshot was just taken in the app: keep this screen and offer to send it.
    func offer() {
        guard phase == .idle, service != nil, let shot = Self.captureScreen() else { return }
        image = shot
        phase = .offering
        showWindow()
        offerTimeout?.cancel()
        offerTimeout = Task {
            try? await Task.sleep(for: .seconds(6))
            if !Task.isCancelled, phase == .offering { cancel() }
        }
    }

    func cancel() {
        offerTimeout?.cancel()
        stopRecording(transcribe: false)
        if let voice { try? FileManager.default.removeItem(at: voice) }
        voice = nil
        voiceSeconds = 0
        image = nil
        strokes = []
        note = ""
        error = nil
        phase = .idle
        hideWindow()
    }

    // MARK: Drawing

    func draw(to point: CGPoint, starting: Bool) {
        let p = CGPoint(x: min(max(point.x, 0), 1), y: min(max(point.y, 0), 1))
        if starting || strokes.isEmpty { strokes.append([p]) } else { strokes[strokes.count - 1].append(p) }
    }

    func undo() {
        if !strokes.isEmpty { strokes.removeLast() }
    }

    // MARK: Voice

    func toggleRecording() async {
        if recording { stopRecording(transcribe: true); return }
        guard await AVAudioApplication.requestRecordPermission() else {
            error = "MyApp needs the microphone for a voice note (Settings → MyApp → Microphone)."
            return
        }
        #if os(iOS)
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker])
        try? session.setActive(true)
        #endif
        if let voice { try? FileManager.default.removeItem(at: voice) }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("voice-\(UUID().uuidString).m4a")
        let settings: [String: Any] = [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 44_100, AVNumberOfChannelsKey: 1,
                                       AVEncoderAudioQualityKey: AVAudioQuality.high.rawValue]
        do {
            let recorder = try AVAudioRecorder(url: url, settings: settings)
            guard recorder.record() else { throw CocoaError(.fileWriteUnknown) }
            self.recorder = recorder
            voice = url
            recording = true
            error = nil
        } catch {
            self.error = "The voice note couldn't start."
        }
    }

    private func stopRecording(transcribe: Bool) {
        guard let recorder, recording else { return }
        voiceSeconds = recorder.currentTime
        recorder.stop()
        self.recorder = nil
        recording = false
        #if os(iOS)
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        #endif
        guard transcribe, let voice else { return }
        let seconds = voiceSeconds
        transcribing = true
        Task {
            let text = await FeedbackRecorder.transcribe(voice, seconds: seconds)
            transcribing = false
            if let text, !text.isEmpty {
                note = note.isEmpty ? text : note + "\n" + text
            }
        }
    }

    // MARK: Sending

    func send() async {
        guard let service, let image, phase == .editing else { return }
        stopRecording(transcribe: false)
        phase = .sending
        let marked = Self.render(image, strokes: strokes)
        let output = FileManager.default.temporaryDirectory.appendingPathComponent("screenshot-\(UUID().uuidString).mp4")
        let seconds = max(3, voiceSeconds)
        guard let marked, await ScreenshotVideo.make(image: marked, audio: voice, seconds: seconds, to: output) else {
            error = "The screenshot couldn't be prepared."
            phase = .editing
            return
        }
        let text = note.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            try await service.send(text.isEmpty ? "(screenshot)" : text, recording: output)
            try? FileManager.default.removeItem(at: output)
            await onSent?()
            cancel()
        } catch {
            try? FileManager.default.removeItem(at: output)
            self.error = "Couldn't send: \(error.localizedDescription)"
            phase = .editing
        }
    }

    // MARK: Pictures

    /// The screenshot with the strokes painted on: yellow over a soft dark edge, as in recorded
    /// feedback, so they show on light and dark screens.
    nonisolated static func render(_ image: CGImage, strokes: [[CGPoint]]) -> CGImage? {
        let w = image.width, h = image.height
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        let scale = CGFloat(max(w, h)) / 400
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)
        for (colour, width) in [(CGColor(red: 0, green: 0, blue: 0, alpha: 0.35), 4.5 * scale),
                                (CGColor(red: 1, green: 0.8, blue: 0, alpha: 1), 3 * scale)] {
            ctx.setStrokeColor(colour)
            ctx.setLineWidth(width)
            for stroke in strokes {
                // The unit square has y down; the context has y up.
                let points = stroke.map { CGPoint(x: $0.x * CGFloat(w), y: (1 - $0.y) * CGFloat(h)) }
                guard let first = points.first else { continue }
                ctx.beginPath()
                ctx.move(to: first)
                for p in points.dropFirst() { ctx.addLine(to: p) }
                if points.count == 1 { ctx.addLine(to: CGPoint(x: first.x + 0.5, y: first.y)) }
                ctx.strokePath()
            }
        }
        return ctx.makeImage()
    }

    /// The app's own window as it looks now (not the feedback window).
    static func captureScreen() -> CGImage? {
        #if os(iOS)
        guard let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene })
            .first(where: { $0.activationState == .foregroundActive }) else { return nil }
        let windows = scene.windows.filter { !$0.isHidden && $0.windowLevel < .alert && !($0 is OverlayWindow) }
            .sorted { $0.windowLevel < $1.windowLevel }
        guard let main = windows.first else { return nil }
        let format = UIGraphicsImageRendererFormat()
        format.scale = min(main.traitCollection.displayScale, 2)
        let picture = UIGraphicsImageRenderer(bounds: main.bounds, format: format).image { _ in
            for window in windows { window.drawHierarchy(in: window.frame, afterScreenUpdates: false) }
        }
        return picture.cgImage
        #else
        guard let window = NSApp.mainWindow ?? NSApp.keyWindow ?? NSApp.windows.first(where: { $0.isVisible }),
              let view = window.contentView,
              let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return nil }
        view.cacheDisplay(in: view.bounds, to: rep)
        return rep.cgImage
        #endif
    }

    // MARK: The window

    private func showWindow() {
        #if os(iOS)
        if window == nil {
            guard let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene })
                .first(where: { $0.activationState == .foregroundActive }) else { return }
            let window = PassThroughWindow(windowScene: scene)
            window.windowLevel = .alert + 2
            window.backgroundColor = .clear
            window.snap = self
            let host = UIHostingController(rootView: ScreenshotFeedbackRoot(snap: self).tint(Color.accentColor))
            host.view.backgroundColor = .clear
            window.rootViewController = host
            window.isHidden = false
            self.window = window
        }
        #else
        guard phase == .editing || phase == .sending else { return }
        if window == nil {
            let host = NSHostingController(rootView: ScreenshotFeedbackView(snap: self))
            let window = NSWindow(contentViewController: host)
            window.title = "Screenshot Feedback"
            window.setContentSize(NSSize(width: 760, height: 720))
            window.isReleasedWhenClosed = false
            self.window = window
        }
        window?.center()
        window?.makeKeyAndOrderFront(nil)
        #endif
    }

    private func hideWindow() {
        #if os(iOS)
        window?.isHidden = true
        #else
        window?.close()
        #endif
        window = nil
    }

    #if os(iOS)
    /// While only the banner shows, touches elsewhere go to the app.
    var bannerFrame: CGRect = .zero
    #endif
}

#if os(iOS)
/// The feedback window: the whole screen while editing; only the banner while offering.
final class PassThroughWindow: UIWindow {
    weak var snap: ScreenshotFeedback?

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        let hit = super.hitTest(point, with: event)
        guard let snap else { return nil }
        if snap.phase == .offering { return snap.bannerFrame.contains(point) ? hit : nil }
        return hit
    }
}
#endif

/// A still picture with an optional voice note, as an mp4 (the format recorded feedback uses).
enum ScreenshotVideo {
    static let longSide: CGFloat = 1280

    static func make(image: CGImage, audio: URL?, seconds: Double, to output: URL) async -> Bool {
        let picture = FileManager.default.temporaryDirectory.appendingPathComponent("still-\(UUID().uuidString).mp4")
        defer { try? FileManager.default.removeItem(at: picture) }
        guard await still(image, seconds: seconds, to: picture) else { return false }
        guard let audio else {
            do {
                try FileManager.default.moveItem(at: picture, to: output)
                return true
            } catch {
                return false
            }
        }
        // The picture's track and the voice's track, together.
        let composition = AVMutableComposition()
        do {
            let video = AVURLAsset(url: picture), sound = AVURLAsset(url: audio)
            guard let v = try await video.loadTracks(withMediaType: .video).first,
                  let track = composition.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid)
            else { return false }
            let length = try await video.load(.duration)
            try track.insertTimeRange(CMTimeRange(start: .zero, duration: length), of: v, at: .zero)
            if let a = try await sound.loadTracks(withMediaType: .audio).first,
               let audioTrack = composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) {
                let soundLength = try await sound.load(.duration)
                try audioTrack.insertTimeRange(CMTimeRange(start: .zero, duration: CMTimeMinimum(soundLength, length)), of: a, at: .zero)
            }
            guard let session = AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetPassthrough) else { return false }
            try await session.export(to: output, as: .mp4)
            return true
        } catch {
            return false
        }
    }

    /// The picture held for `seconds`: one frame at the start and the same frame at the end.
    private static func still(_ image: CGImage, seconds: Double, to url: URL) async -> Bool {
        let scale = min(1, longSide / CGFloat(max(image.width, image.height)))
        let width = Int((CGFloat(image.width) * scale / 2).rounded()) * 2
        let height = Int((CGFloat(image.height) * scale / 2).rounded()) * 2
        guard width > 0, height > 0, let writer = try? AVAssetWriter(outputURL: url, fileType: .mp4) else { return false }
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: width, AVVideoHeightKey: height,
        ])
        input.expectsMediaDataInRealTime = false
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32ARGB, kCVPixelBufferWidthKey as String: width,
            kCVPixelBufferHeightKey as String: height,
        ])
        guard writer.canAdd(input) else { return false }
        writer.add(input)
        guard writer.startWriting() else { return false }
        writer.startSession(atSourceTime: .zero)
        guard let buffer = pixelBuffer(image, width: width, height: height) else { return false }
        let end = CMTime(seconds: seconds, preferredTimescale: 600)
        for time in [CMTime.zero, end] {
            while !input.isReadyForMoreMediaData { try? await Task.sleep(for: .milliseconds(10)) }
            guard adaptor.append(buffer, withPresentationTime: time) else { return false }
        }
        input.markAsFinished()
        writer.endSession(atSourceTime: end)
        await writer.finishWriting()
        return writer.status == .completed
    }

    private static func pixelBuffer(_ image: CGImage, width: Int, height: Int) -> CVPixelBuffer? {
        var buffer: CVPixelBuffer?
        let attributes = [kCVPixelBufferCGImageCompatibilityKey: true, kCVPixelBufferCGBitmapContextCompatibilityKey: true] as CFDictionary
        guard CVPixelBufferCreate(kCFAllocatorDefault, width, height, kCVPixelFormatType_32ARGB, attributes, &buffer) == kCVReturnSuccess,
              let buffer else { return nil }
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        guard let ctx = CGContext(data: CVPixelBufferGetBaseAddress(buffer), width: width, height: height, bitsPerComponent: 8,
                                  bytesPerRow: CVPixelBufferGetBytesPerRow(buffer), space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue) else { return nil }
        ctx.interpolationQuality = .high
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return buffer
    }
}
