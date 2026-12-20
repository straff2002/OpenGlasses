import SwiftUI

/// Launched with `--run …` it measures and writes results; opened by hand it records test phrases.
@main
struct BenchApp: App {
    @StateObject private var runner = Runner()

    var body: some Scene {
        WindowGroup {
            if runner.wantsRun {
                VStack(alignment: .leading, spacing: 12) {
                    Text("Speech bench").font(.title2.bold())
                    Text(runner.status).monospacedDigit()
                    Text("Keep this open and the phone unlocked until it says DONE.").font(.footnote).foregroundStyle(.secondary)
                    ScrollView { Text(runner.log.suffix(30).joined(separator: "\n")).font(.caption.monospaced()) }
                }
                .padding()
                .onAppear { runner.start() }
            } else {
                RecordView()
            }
        }
    }
}
