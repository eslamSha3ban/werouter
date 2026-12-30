import Charts
import SwiftUI

struct UsagePoint: Identifiable {
    let id: String
    let day: String
    let gb: Double
}

struct UsageView: View {
    @EnvironmentObject var model: AppModel
    @State private var span = 7
    @State private var signingIn = false
    @State private var editing = false
    @State private var user = ""
    @State private var password = ""

    private var points: [UsagePoint] {
        (0..<span).reversed().compactMap { Calendar.current.date(byAdding: .day, value: -$0, to: Date()) }.map {
            let key = UsageLog.key($0)
            return UsagePoint(id: key, day: String(key.suffix(5)), gb: Double(model.usage.days[key] ?? 0) / 1e9)
        }
    }

    var body: some View {
        Page(title: tr("استهلاك الباقة", "Plan usage")) {
            if let q = model.quota { quota(q) }
            account
            if model.quota != nil {
                Card(title: tr("الاستهلاك اليومي", "Daily usage"), icon: "chart.bar.fill") {
                    Picker("", selection: $span) {
                        Text(tr("7 أيام", "7 days")).tag(7)
                        Text(tr("30 يوم", "30 days")).tag(30)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(width: 220)
                    Chart(points) { point in
                        BarMark(x: .value("day", point.day), y: .value("GB", point.gb))
                            .foregroundStyle(Theme.accent)
                            .cornerRadius(4)
                    }
                    .chartYAxisLabel("GB")
                    .environment(\.layoutDirection, .leftToRight)
                    .frame(height: 220)
                    Text(tr("الرسم بيبدأ من أول قراءة، فسيب التطبيق مفتوح في شريط القوايم. الأرقام من حساب WE وممكن تتأخر، ومش لكل جهاز.",
                            "The chart starts at the first reading, so leave the app in the menu bar. Figures come from your WE account, may lag, and are not per device."))
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .sheet(isPresented: $signingIn) { signInSheet }
    }

    @ViewBuilder
    private func quota(_ q: Quota) -> some View {
        HStack(spacing: 14) {
            Stat(title: tr("متبقي من ", "Left of ") + "\(Int(q.total)) GB", value: String(format: "%.1f GB", q.remain),
                 icon: "chart.pie.fill", color: .green)
            Stat(title: tr("المستهلك", "Used"), value: String(format: "%.1f GB", q.used), icon: "arrow.down.circle.fill")
            Stat(title: tr("فاضل على التجديد", "Days to renewal"), value: "\(q.daysLeft)", icon: "calendar", color: .orange)
            Stat(title: tr("المتاح في اليوم", "Daily allowance"),
                 value: String(format: "%.1f GB", q.remain / Double(max(q.daysLeft, 1))),
                 icon: "gauge.with.dots.needle.50percent", color: .cyan)
        }
        ProgressView(value: min(1, max(0, q.used / q.total)))
        Text([q.plan, q.number, tr("التجديد ", "Renews ") + q.expire.formatted(date: .abbreviated, time: .omitted),
              tr("آخر تحديث ", "Updated ") + q.updated.formatted(date: .omitted, time: .shortened)]
            .compactMap { $0 }.joined(separator: " • "))
            .font(.caption).foregroundStyle(.secondary)
    }

    private var account: some View {
        Card(title: tr("حساب My WE", "My WE account"), icon: "person.crop.circle") {
            let saved = model.line.flatMap { WELogin(vault: $0.vault).saved }
            if saved == nil || editing {
                Text(tr("البيانات بتتحفظ على الماك ده بس، وبتتبعت لموقع my.te.eg فقط",
                        "Saved on this Mac only and sent only to my.te.eg"))
                    .font(.caption).foregroundStyle(.secondary)
                Field(title: tr("رقم الخدمة (Service number)", "Service number"), text: $user)
                Field(title: tr("باسورد My WE", "My WE password"), text: $password, secret: true)
                Button(tr("حفظ وهات الاستهلاك", "Save and fetch usage")) {
                    model.saveWELogin(user: user, password: password)
                    password = ""
                    editing = false
                }
                .buttonStyle(.borderedProminent)
                .disabled(user.isEmpty || password.isEmpty)
            }
            if model.needsLogin {
                Text(tr("مقدرتش أجيب الأرقام. دوس «ادخل يدوي» وسجل الدخول بنفسك",
                        "Couldn't read the figures. Press Sign in manually"))
                    .foregroundStyle(.orange)
            }
            HStack {
                Button(tr("تحديث", "Refresh")) { model.refreshQuota(manual: true) }
                    .disabled(model.fetchingQuota)
                if model.fetchingQuota { ProgressView().controlSize(.small) }
                Button(tr("ادخل يدوي", "Sign in manually")) {
                    model.stopFetching()
                    signingIn = true
                }
                if saved != nil {
                    Button(tr("غيّر البيانات", "Change details")) {
                        user = saved?.user ?? ""
                        editing = true
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var signInSheet: some View {
        if let line = model.line {
            VStack(spacing: 8) {
                WEWebView(storeID: line.id, vault: line.vault) { q in
                    model.received(q, for: line)
                    signingIn = false
                }
                .environment(\.layoutDirection, .leftToRight)
                .frame(width: 420, height: 640)
                Button(tr("إغلاق", "Close")) { signingIn = false }
            }
            .padding(.bottom, 10)
        }
    }
}
