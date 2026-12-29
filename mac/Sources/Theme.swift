import SwiftUI

enum Theme {
    static let accent = Color(red: 0.62, green: 0.42, blue: 1.0)
}

struct Backdrop: View {
    var body: some View {
        ZStack {
            LinearGradient(colors: [Color(red: 0.09, green: 0.06, blue: 0.20),
                                    Color(red: 0.03, green: 0.03, blue: 0.07),
                                    Color(red: 0.12, green: 0.04, blue: 0.22)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            RadialGradient(colors: [Theme.accent.opacity(0.30), .clear], center: .topTrailing, startRadius: 0, endRadius: 620)
            RadialGradient(colors: [Color.indigo.opacity(0.35), .clear], center: .bottomLeading, startRadius: 0, endRadius: 640)
        }
        .ignoresSafeArea()
    }
}

extension View {
    /// Liquid Glass on macOS 26; a frosted, lit-edge imitation on older systems.
    @ViewBuilder
    func glass<S: Shape>(_ shape: S) -> some View {
        if #available(macOS 26.0, *) {
            self.glassEffect(.regular, in: shape)
        } else {
            self
                .background {
                    shape.fill(.ultraThinMaterial)
                        .shadow(color: .black.opacity(0.3), radius: 10, y: 5)
                }
                .overlay {
                    shape.fill(LinearGradient(colors: [.white.opacity(0.10), .clear], startPoint: .top, endPoint: .center))
                        .allowsHitTesting(false)
                }
                .overlay {
                    shape.stroke(LinearGradient(colors: [.white.opacity(0.40), .white.opacity(0.06), .white.opacity(0.18)],
                                                startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 1)
                        .allowsHitTesting(false)
                }
        }
    }

    func card() -> some View {
        padding(18)
            .frame(maxWidth: .infinity, alignment: .leading)
            .glass(RoundedRectangle(cornerRadius: 20, style: .continuous))
    }
}

struct Card<Content: View>: View {
    let title: String
    let icon: String
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label(title, systemImage: icon).font(.headline)
            content
        }
        .card()
    }
}

struct Page<Content: View>: View {
    let title: String
    @ViewBuilder var content: Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text(title).font(.system(size: 28, weight: .bold, design: .rounded))
                content
            }
            .padding(24)
            .frame(maxWidth: 900)
            .frame(maxWidth: .infinity)
        }
    }
}

struct Stat: View {
    let title: String
    let value: String
    let icon: String
    var color = Theme.accent

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Image(systemName: icon).font(.title2).foregroundStyle(color)
            Text(value).font(.system(size: 26, weight: .bold, design: .rounded))
                .lineLimit(1).minimumScaleFactor(0.5)
                .environment(\.layoutDirection, .leftToRight)
            Text(title).foregroundStyle(.secondary).font(.callout)
        }
        .card()
    }
}

struct Field: View {
    let title: String
    @Binding var text: String
    var secret = false

    var body: some View {
        Group {
            if secret { SecureField(title, text: $text) } else { TextField(title, text: $text) }
        }
        .textFieldStyle(.plain)
        .autocorrectionDisabled()
        .padding(10)
        .background(.white.opacity(0.08), in: Capsule())
    }
}
