// The recording controls, the drawing layer and the review sheet for recorded feedback
// (FeedbackRecorder.swift). Controls are a capsule at the top: a red dot and the time, Draw,
// Clear and Stop, each at least 44 pt. Drag the capsule to move it out of the way (owner
// feedback on build 19); it stays on screen. Strokes fade a few seconds after the finger lifts, and
// every tap that goes through to the app leaves a brief ring, so the video shows what was
// pointed at.
import AVKit
import SelfDriveCore
import SwiftUI

struct RecorderOverlay: View {
    @Environment(FeedbackRecorder.self) private var recorder
    /// Where the controls were moved to, from the top centre.
    @State private var moved: CGSize = .zero
    @GestureState private var dragging: CGSize = .zero
    @State private var area: CGSize = .zero

    var body: some View {
        let quiet = recorder.strokes.isEmpty && recorder.taps.isEmpty
        ZStack {
            TimelineView(.animation(minimumInterval: 1.0 / 30, paused: quiet)) { context in
                Canvas { gc, _ in
                    Self.draw(strokes: recorder.strokes, taps: recorder.taps, now: context.date, in: &gc)
                }
            }
            .allowsHitTesting(false)
            if recorder.drawing {
                Color.white.opacity(0.001)
                    .contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 0)
                        .onChanged { recorder.draw(to: $0.location) }
                        .onEnded { _ in recorder.endStroke() })
            }
        }
        .ignoresSafeArea()
        .onGeometryChange(for: CGSize.self) { $0.size } action: { area = $0 }
        .overlay(alignment: .top) {
            RecorderControls()
                // Inside the offset, so the frame the window lets touches through for moves too.
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { recorder.controlFrame = $0 }
                .offset(x: moved.width + dragging.width, y: moved.height + dragging.height)
                .gesture(DragGesture(minimumDistance: 8, coordinateSpace: .global)
                    .updating($dragging) { value, state, _ in state = value.translation }
                    .onEnded { value in
                        moved = clamped(CGSize(width: moved.width + value.translation.width,
                                               height: moved.height + value.translation.height))
                    })
                .padding(.top, 4)
        }
    }

    /// Keeps the controls on screen: centred left to right at most half the width away, and
    /// between the top and about 90 pt from the bottom.
    private func clamped(_ offset: CGSize) -> CGSize {
        guard area.width > 0, area.height > 0 else { return offset }
        let side = max(0, area.width / 2 - 80)
        return CGSize(width: min(side, max(-side, offset.width)), height: min(max(0, area.height - 90), max(0, offset.height)))
    }

    static func draw(strokes: [FeedbackRecorder.Stroke], taps: [FeedbackRecorder.Tap], now: Date, in gc: inout GraphicsContext) {
        let colour = Color.yellow
        for stroke in strokes {
            var alpha = 1.0
            if let ended = stroke.ended {
                let age = now.timeIntervalSince(ended) - FeedbackRecorder.strokeHold
                alpha = age <= 0 ? 1 : max(0, 1 - age / FeedbackRecorder.strokeFade)
            }
            guard alpha > 0, let first = stroke.points.first else { continue }
            var path = Path()
            path.move(to: first)
            for p in stroke.points.dropFirst() { path.addLine(to: p) }
            if stroke.points.count == 1 { path.addEllipse(in: CGRect(x: first.x - 3, y: first.y - 3, width: 6, height: 6)) }
            gc.stroke(path, with: .color(.black.opacity(0.35 * alpha)), style: StrokeStyle(lineWidth: 9, lineCap: .round, lineJoin: .round))
            gc.stroke(path, with: .color(colour.opacity(alpha)), style: StrokeStyle(lineWidth: 6, lineCap: .round, lineJoin: .round))
        }
        for tap in taps {
            let t = now.timeIntervalSince(tap.at) / FeedbackRecorder.tapLife
            guard t >= 0, t < 1 else { continue }
            let r = 14 + 26 * t
            let ring = Path(ellipseIn: CGRect(x: tap.point.x - r, y: tap.point.y - r, width: r * 2, height: r * 2))
            gc.stroke(ring, with: .color(colour.opacity(1 - t)), lineWidth: 4)
        }
    }
}

private struct RecorderControls: View {
    @Environment(FeedbackRecorder.self) private var recorder

    var body: some View {
        HStack(spacing: 6) {
            HStack(spacing: 6) {
                Circle().fill(.red).frame(width: 10, height: 10)
                if let start = recorder.startedAt {
                    Text(timerInterval: start...Date.distantFuture, countsDown: false)
                        .font(.subheadline.weight(.semibold).monospacedDigit())
                        .frame(minWidth: 44)
                } else {
                    Text("…").font(.subheadline.weight(.semibold))
                }
            }
            .padding(.leading, 12)
            Button { recorder.drawing.toggle() } label: {
                Label("Draw", systemImage: recorder.drawing ? "pencil.tip.crop.circle.fill" : "pencil.tip.crop.circle")
                    .labelStyle(.iconOnly)
                    .font(.title2)
                    .foregroundStyle(recorder.drawing ? AnyShapeStyle(.yellow) : AnyShapeStyle(.primary))
                    .frame(width: Metrics.tap, height: Metrics.tap)
            }
            .accessibilityLabel(recorder.drawing ? "Stop drawing" : "Draw")
            if !recorder.strokes.isEmpty {
                Button { recorder.clear() } label: {
                    Image(systemName: "eraser").font(.title3).frame(width: Metrics.tap, height: Metrics.tap)
                }
                .accessibilityLabel("Clear drawing")
            }
            Button { recorder.stop() } label: {
                Image(systemName: "stop.fill")
                    .font(.headline)
                    .foregroundStyle(.white)
                    .frame(width: Metrics.tap, height: Metrics.tap)
                    .background(.red, in: Circle())
            }
            .accessibilityLabel("Stop recording")
            .disabled(recorder.phase != .recording)
        }
        .buttonStyle(.plain)
        .padding(4)
        .background(.regularMaterial, in: Capsule())
        .shadow(color: .black.opacity(0.2), radius: 8, y: 2)
    }
}

/// After stopping: the video, what was said (editable), Send or Discard.
struct RecordedFeedbackSheet: View {
    @Environment(FeedbackRecorder.self) private var recorder
    @Environment(\.dismiss) private var dismiss
    @State private var player: AVPlayer?

    var body: some View {
        @Bindable var bound = recorder
        NavigationStack {
            Form {
                if let player {
                    Section {
                        VideoPlayer(player: player)
                            .frame(height: 320)
                            .listRowInsets(EdgeInsets())
                    } footer: {
                        Text("\(Format.duration(recorder.duration)) recording. It shows whatever was on screen. It is stored privately and only used to work on your feedback.")
                    }
                }
                Section {
                    TextField("What you said", text: $bound.transcript, axis: .vertical)
                        .lineLimit(3...10)
                } header: {
                    Text("What you said")
                } footer: {
                    Text(recorder.transcript.isEmpty ? "Couldn't write out the audio on this device. Add a line if you like; the video is sent either way."
                        : "Written out on this device. Fix anything it misheard.")
                }
                if let error = recorder.error {
                    Text(error).foregroundStyle(.red).font(.footnote)
                }
            }
            .formStyle(.grouped)
            .navigationTitle("Recorded Feedback")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Discard", role: .destructive) { recorder.discard() }
                        .disabled(recorder.phase == .sending)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(recorder.phase == .sending ? "Sending…" : "Send") {
                        Task { await recorder.send() }
                    }
                    .disabled(recorder.phase != .review)
                }
            }
            .interactiveDismissDisabled(recorder.phase == .sending)
            .onAppear { if let url = recorder.video { player = AVPlayer(url: url) } }
            .onDisappear { player?.pause() }
        }
        #if os(macOS)
        .frame(minWidth: 480, minHeight: 560)
        #endif
    }
}

/// While the video is being made smaller and written out.
struct RecorderFinishingBanner: View {
    var body: some View {
        HStack(spacing: 10) {
            ProgressView()
            Text("Preparing your recording…").font(.subheadline.weight(.medium))
        }
        .padding(.horizontal, 18)
        .frame(minHeight: Metrics.tap)
        .background(.regularMaterial, in: Capsule())
        .padding(.top, 8)
    }
}
