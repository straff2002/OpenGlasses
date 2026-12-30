import SwiftUI

/// Recording on the watch itself: Record, and while it runs a red mark, the time and Stop. None of
/// it needs the iPhone in reach, unlike everything else on this screen.
struct WatchRecorderView: View {
    @ObservedObject var recorder: WatchRecorder
    let accent: Color
    @ScaledMetric(relativeTo: .headline) private var buttonHeight: CGFloat = 34

    var body: some View {
        VStack(spacing: 4) {
            switch recorder.phase {
            case .idle, .starting:
                recordButton
            case .recording(let since):
                running {
                    // Counts by itself, on the dimmed screen too.
                    Text(since, style: .timer)
                }
            case .paused(let recorded):
                running {
                    Text(Duration.seconds(recorded).formatted(
                        .time(pattern: recorded < 3_600 ? .minuteSecond : .hourMinuteSecond)))
                }
            }
            if let message = recorder.message {
                Text(message)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            if recorder.waitingCount > 0 {
                Label("Waiting for your iPhone: \(recorder.waitingCount)", systemImage: "iphone.and.arrow.forward")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityLabel("Recordings waiting for your iPhone: \(recorder.waitingCount)")
            }
        }
    }

    private var recordButton: some View {
        Button {
            Task { await recorder.start() }
        } label: {
            Label {
                // Its own key: "Record" is also the button that writes a stock count down.
                Text(verbatim: BetaMark.name(String(localized: "Record (a meeting)", defaultValue: "Record")))
            } icon: {
                if recorder.phase == .starting {
                    ProgressView().frame(width: 18, height: 18)
                } else {
                    Image(systemName: "record.circle").foregroundStyle(.red)
                }
            }
            .font(.footnote.weight(.semibold))
            .frame(maxWidth: .infinity, minHeight: buttonHeight)
            .contentShape(Capsule())
            .glassEffect(.regular.interactive(), in: .capsule)
        }
        .buttonStyle(.plain)
        .disabled(recorder.phase == .starting)
        .accessibilityHint("Records with your watch's microphone. Your iPhone doesn't need to be near.")
        .accessibilityIdentifier("watchRecord")
    }

    private var isPaused: Bool {
        if case .paused = recorder.phase { return true }
        return false
    }

    private func running(@ViewBuilder time: () -> Text) -> some View {
        VStack(spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: isPaused ? "pause.circle.fill" : "record.circle.fill")
                    .foregroundStyle(isPaused ? Color.secondary : Color.red)
                    .accessibilityHidden(true)
                Text(isPaused ? "Paused" : "Recording")
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                Spacer(minLength: 4)
                time().monospacedDigit()
            }
            .font(.headline)
            .accessibilityElement(children: .combine)

            HStack(spacing: 6) {
                if isPaused {
                    Button("Resume") { Task { await recorder.resume() } }
                        .tint(accent)
                        .accessibilityIdentifier("watchRecordResume")
                }
                Button("Stop", role: .destructive) { recorder.stop() }
                    .tint(.red)
                    .accessibilityLabel("Stop recording")
                    .accessibilityIdentifier("watchRecordStop")
            }
            .buttonStyle(.glassProminent)
        }
        .padding(10)
        .glassEffect(.regular, in: .rect(cornerRadius: 16))
    }
}
