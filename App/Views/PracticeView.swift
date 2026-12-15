import FWordCore
import SwiftUI

/// Full-screen practice mode: big score that follows the playhead, slow-down 50–150 %,
/// a bar or section to loop, and count-in. Tapping a bar moves the play position there.
struct PracticeView: View {
    let session: StudioSession
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var zoom: CGFloat = 1.15
    @State private var showControls = true

    private let speedPresets: [Double] = [0.5, 0.75, 1.0, 1.25, 1.5]

    var body: some View {
        let playback = model.playback
        let c = session.composition
        VStack(spacing: 0) {
            header(c)
            ScoreView(composition: c, revision: session.revision, zoom: zoom, highlight: highlight,
                      autoScroll: true) { item in
                guard let item else { return }
                playback.seek(toBar: c.bar(ofTick: item.start))
            }
            .background(Theme.background)
            if showControls { controls(c) }
        }
        .background(Theme.background.ignoresSafeArea())
        .statusBarHidden()
        .persistentSystemOverlays(.hidden)
        .onDisappear { if playback.state == .playing { playback.pause() } }
    }

    private var highlight: ScoreHighlight {
        var h = ScoreHighlight()
        h.playingNoteID = model.playback.currentNoteID
        h.playheadTick = model.playback.state == .stopped ? nil : model.playback.currentTick
        return h
    }

    private func header(_ c: Composition) -> some View {
        HStack(spacing: 12) {
            Button { dismiss() } label: {
                Image(systemName: "xmark").font(.headline).frame(width: 40, height: 40)
                    .background(Theme.surfaceHigh, in: Circle())
            }
            .accessibilityLabel("Close practice mode")
            VStack(alignment: .leading, spacing: 1) {
                Text("PRACTICE").font(.caption2.weight(.heavy)).tracking(2).foregroundStyle(Theme.accent)
                Text(c.title).font(.headline).lineLimit(1)
            }
            Spacer()
            Button { zoom = max(0.75, zoom - 0.15) } label: { Image(systemName: "textformat.size.smaller").frame(width: 36, height: 36) }
                .accessibilityLabel("Smaller score")
            Button { zoom = min(1.6, zoom + 0.15) } label: { Image(systemName: "textformat.size.larger").frame(width: 36, height: 36) }
                .accessibilityLabel("Larger score")
            Button { withAnimation(.snappy) { showControls.toggle() } } label: {
                Image(systemName: showControls ? "chevron.down.circle" : "chevron.up.circle").font(.title3).frame(width: 36, height: 36)
            }
            .accessibilityLabel(showControls ? "Hide controls" : "Show controls")
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
    }

    private func controls(_ c: Composition) -> some View {
        let playback = model.playback
        return VStack(spacing: 12) {
            // Section / bars
            HStack {
                Menu {
                    Button("Whole song") { playback.setLoopBars(nil) }
                    ForEach(c.sections) { s in
                        Button("\(s.kind.displayName) · bars \(s.startBar + 1)–\(s.endBar)") {
                            playback.setLoopBars(s.startBar..<min(c.barCount, s.endBar))
                        }
                    }
                } label: {
                    Label(rangeLabel(c), systemImage: "rectangle.split.3x1")
                        .font(.subheadline.weight(.semibold))
                        .padding(.horizontal, 12).frame(height: 36)
                        .background(Theme.surfaceHigh, in: Capsule())
                }
                Spacer()
                barStepper(c)
            }
            // Speed
            VStack(spacing: 6) {
                HStack {
                    Text("SPEED").font(.caption2.weight(.heavy)).tracking(1.5).foregroundStyle(Theme.textSecondary)
                    Spacer()
                    Text("\(Int((playback.speed * 100).rounded()))% · \(Int((Double(c.tempo) * playback.speed).rounded())) BPM")
                        .font(.caption.weight(.bold)).monospacedDigit()
                }
                Slider(value: Binding(get: { playback.speed }, set: { playback.setSpeed($0) }), in: 0.5...1.5, step: 0.05)
                HStack(spacing: 6) {
                    ForEach(speedPresets, id: \.self) { v in
                        Button("\(Int(v * 100))%") { playback.setSpeed(v) }
                            .font(.caption.weight(.bold))
                            .frame(maxWidth: .infinity, minHeight: 30)
                            .background(abs(playback.speed - v) < 0.001 ? Theme.accent : Theme.surfaceHigh, in: Capsule())
                            .foregroundStyle(.white)
                    }
                }
                .buttonStyle(.plain)
            }
            // Transport
            HStack(spacing: 0) {
                chip("Count-in \(playback.countInBars == 0 ? "off" : "\(playback.countInBars)")", isOn: playback.countInBars > 0) {
                    playback.setCountInBars((playback.countInBars + 1) % 3)
                }
                Spacer(minLength: 8)
                Button { playback.restart() } label: { Image(systemName: "backward.end.fill").font(.title3).frame(width: 46, height: 46) }
                    .accessibilityLabel("Restart")
                Button { playback.togglePlay() } label: {
                    Image(systemName: playback.state == .playing ? "pause.fill" : "play.fill")
                        .font(.system(size: 26, weight: .bold)).frame(width: 64, height: 64)
                        .background(Theme.accent, in: Circle())
                }
                .accessibilityLabel(playback.state == .playing ? "Pause" : "Play")
                Button { playback.stop() } label: { Image(systemName: "stop.fill").font(.title3).frame(width: 46, height: 46) }
                    .accessibilityLabel("Stop")
                Spacer(minLength: 8)
                chip("Loop", isOn: playback.loopEnabled) { playback.setLoopEnabled(!playback.loopEnabled) }
                chip("Click", isOn: playback.metronome) { playback.setMetronome(!playback.metronome) }
            }
            .foregroundStyle(.white)
            if playback.isCountingIn {
                Text("Count-in…").font(.caption.weight(.bold)).foregroundStyle(Theme.warning)
            } else if playback.state == .stopped, let t = playback.pendingStartTick {
                Text("Play starts at bar \(c.bar(ofTick: t) + 1)").font(.caption.weight(.bold)).foregroundStyle(Theme.textSecondary)
            } else if playback.state == .stopped {
                Text("Tap a bar to start playback there").font(.caption).foregroundStyle(Theme.textSecondary)
            }
        }
        .padding(14)
        .background(Theme.surface)
    }

    private func rangeLabel(_ c: Composition) -> String {
        guard let r = model.playback.loopBars else { return "Whole song" }
        if let s = c.sections.first(where: { $0.startBar == r.lowerBound && $0.endBar == r.upperBound }) { return s.kind.displayName }
        return r.count == 1 ? "Bar \(r.lowerBound + 1)" : "Bars \(r.lowerBound + 1)–\(r.upperBound)"
    }

    /// Moves the practice window one bar range at a time (or selects the current bar).
    private func barStepper(_ c: Composition) -> some View {
        let playback = model.playback
        return HStack(spacing: 4) {
            Button {
                let r = playback.loopBars ?? currentBar(c)..<(currentBar(c) + 1)
                let len = r.count
                let start = max(0, r.lowerBound - len)
                playback.setLoopBars(start..<min(c.barCount, start + len))
            } label: { Image(systemName: "chevron.left").frame(width: 34, height: 34) }
            .accessibilityLabel("Previous bars")
            Button("This bar") {
                let b = currentBar(c)
                playback.setLoopBars(b..<b + 1)
            }
            .font(.caption.weight(.bold))
            Button {
                let r = playback.loopBars ?? currentBar(c)..<(currentBar(c) + 1)
                let len = r.count
                let start = min(c.barCount - len, r.upperBound)
                playback.setLoopBars(max(0, start)..<min(c.barCount, max(0, start) + len))
            } label: { Image(systemName: "chevron.right").frame(width: 34, height: 34) }
            .accessibilityLabel("Next bars")
        }
        .foregroundStyle(.white)
        .background(Theme.surfaceHigh, in: Capsule())
    }

    private func currentBar(_ c: Composition) -> Int {
        guard let t = model.playback.currentTick else { return model.playback.loopBars?.lowerBound ?? 0 }
        return min(c.barCount - 1, Int(t) / c.timeSignature.measureTicks)
    }

    private func chip(_ title: String, isOn: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.caption.weight(.bold))
                .padding(.horizontal, 10).frame(height: 32)
                .background(isOn ? Theme.accentSoft : Theme.surfaceHigh, in: Capsule())
                .foregroundStyle(isOn ? Theme.accent : .white)
        }
        .buttonStyle(.plain)
        .accessibilityValue(isOn ? "On" : "Off")
    }
}
