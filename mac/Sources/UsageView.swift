import Charts
import SwiftUI

struct UsagePoint: Identifiable {
    let id: String
    let day: String
    let kind: String
    let gb: Double
}

struct UsageView: View {
    @EnvironmentObject var model: AppModel
    @State private var span = 7

    private var keys: [String] {
        (0..<span).reversed().compactMap {
            Calendar.current.date(byAdding: .day, value: -$0, to: Date()).map(UsageLog.key)
        }
    }
    private var total: DayUsage {
        keys.reduce(into: DayUsage()) { sum, key in
            sum.down += model.usage.days[key]?.down ?? 0
            sum.up += model.usage.days[key]?.up ?? 0
        }
    }
    private var month: UInt64 {
        let prefix = String(UsageLog.key(Date()).prefix(7))
        return model.usage.days.filter { $0.key.hasPrefix(prefix) }.values.reduce(0) { $0 + $1.down + $1.up }
    }
    private var points: [UsagePoint] {
        keys.flatMap { key -> [UsagePoint] in
            let day = String(key.suffix(5))
            let usage = model.usage.days[key] ?? DayUsage()
            return [UsagePoint(id: key + "d", day: day, kind: tr("تحميل", "Down"), gb: Double(usage.down) / 1e9),
                    UsagePoint(id: key + "u", day: day, kind: tr("رفع", "Up"), gb: Double(usage.up) / 1e9)]
        }
    }

    var body: some View {
        Page(title: tr("استهلاك البيت", "Home usage")) {
            if model.hasCounters == false {
                Label(tr("الراوتر ده مش بيعرض عداد الاستهلاك", "This router does not expose a usage counter"),
                      systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                    .card()
            }
            Picker("", selection: $span) {
                Text(tr("7 أيام", "7 days")).tag(7)
                Text(tr("30 يوم", "30 days")).tag(30)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(width: 220)
            HStack(spacing: 14) {
                Stat(title: tr("تحميل", "Down"), value: bytesText(total.down), icon: "arrow.down.circle.fill")
                Stat(title: tr("رفع", "Up"), value: bytesText(total.up), icon: "arrow.up.circle.fill", color: .cyan)
                Stat(title: tr("إجمالي الشهر", "This month"), value: bytesText(month), icon: "calendar", color: .orange)
            }
            Chart(points) { point in
                BarMark(x: .value("day", point.day), y: .value("GB", point.gb))
                    .foregroundStyle(by: .value("kind", point.kind))
                    .cornerRadius(4)
            }
            .chartForegroundStyleScale(range: [Theme.accent, Color.cyan])
            .chartYAxisLabel("GB")
            .environment(\.layoutDirection, .leftToRight)
            .frame(height: 260)
            .card()
            Text(tr("العداد بيتحسب من وقت ما التطبيق يشتغل، فسيبه مفتوح في شريط القوايم. الأرقام تقديرية. الراوتر مش بيدّي استهلاك كل جهاز لوحده.",
                    "Counting starts when the app first runs, so leave it in the menu bar. Figures are estimates. The router does not report usage per device."))
                .font(.caption).foregroundStyle(.secondary)
        }
    }
}
