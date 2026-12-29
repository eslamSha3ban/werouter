import SwiftUI

struct SpeedView: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject var test: SpeedTest

    var body: some View {
        Page(title: tr("اختبار السرعة", "Speed test")) {
            VStack(spacing: 14) {
                Text(String(format: "%.1f", test.running ? test.live : (test.down ?? 0)))
                    .font(.system(size: 72, weight: .bold, design: .rounded))
                    .contentTransition(.numericText())
                    .animation(.default, value: test.live)
                Text(test.phase.isEmpty ? "Mbps" : test.phase).foregroundStyle(.secondary)
                HStack {
                    value(tr("تحميل Mbps", "Down Mbps"), test.down, "arrow.down")
                    value(tr("رفع Mbps", "Up Mbps"), test.up, "arrow.up")
                    value("Ping ms", test.ping, "timer")
                    value("Jitter ms", test.jitter, "waveform")
                }
                Button(tr("ابدأ القياس", "Start test"), systemImage: "bolt.fill") { test.start() }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .disabled(test.running)
            }
            .frame(maxWidth: .infinity)
            .card()
            if !model.speeds.isEmpty {
                Card(title: tr("آخر القياسات", "History"), icon: "clock") {
                    ForEach(model.speeds) { record in
                        HStack {
                            Text(record.date.formatted(date: .abbreviated, time: .shortened))
                            Spacer()
                            Text(String(format: "↓ %.1f   ↑ %.1f   %.0f ms", record.down, record.up, record.ping))
                                .font(.callout.monospacedDigit())
                                .environment(\.layoutDirection, .leftToRight)
                        }
                    }
                }
            }
        }
    }

    private func value(_ title: String, _ number: Double?, _ icon: String) -> some View {
        VStack(spacing: 4) {
            Image(systemName: icon).foregroundStyle(Theme.accent)
            Text(number.map { String(format: $0 < 100 ? "%.1f" : "%.0f", $0) } ?? "—").font(.headline)
            Text(title).font(.caption2).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
    }
}
