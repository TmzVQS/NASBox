import SwiftUI

extension AppModel.Health {
    var color: Color {
        switch self {
        case .good: return .green
        case .warning: return .orange
        case .critical: return .red
        case .waiting: return .blue
        case .unknown: return .gray
        }
    }
    var symbol: String {
        switch self {
        case .good: return "checkmark.seal.fill"
        case .warning: return "exclamationmark.triangle.fill"
        case .critical: return "xmark.octagon.fill"
        case .waiting: return "shippingbox.fill"
        case .unknown: return "questionmark.circle.fill"
        }
    }
}

/// The rounded surface every block of the app sits on.
struct Card<Content: View>: View {
    var padding: CGFloat = 18
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12) { content }
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .topLeading)
            .background {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(Color(nsColor: .controlBackgroundColor))
                    .shadow(color: .black.opacity(0.07), radius: 10, y: 3)
            }
            .overlay {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.06))
            }
    }
}

struct CardTitle: View {
    let title: String
    let symbol: String
    var tint: Color = .accentColor

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 26, height: 26)
                .background(tint.gradient, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            Text(title).font(.headline)
            Spacer(minLength: 0)
        }
    }
}

struct StatusDot: View {
    let on: Bool
    var body: some View {
        Circle()
            .fill(on ? Color.green : Color.red.opacity(0.85))
            .frame(width: 9, height: 9)
            .overlay(Circle().stroke((on ? Color.green : Color.red).opacity(0.25), lineWidth: 4))
    }
}

struct Pill: View {
    let text: String
    var color: Color = .secondary
    var body: some View {
        Text(text)
            .font(.caption.weight(.semibold))
            .padding(.horizontal, 8).padding(.vertical, 3)
            .foregroundStyle(color)
            .background(color.opacity(0.13), in: Capsule())
    }
}

/// A ring that fills with the used space of a disk.
struct RingGauge: View {
    let fraction: Double
    var lineWidth: CGFloat = 9
    var color: Color { fraction > 0.9 ? .red : fraction > 0.75 ? .orange : .accentColor }

    var body: some View {
        ZStack {
            Circle().stroke(Color.primary.opacity(0.08), lineWidth: lineWidth)
            Circle()
                .trim(from: 0, to: max(0.001, min(fraction, 1)))
                .stroke(color.gradient, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
            Text("\(Int((fraction * 100).rounded())) %")
                .font(.system(.callout, design: .rounded).weight(.semibold))
                .monospacedDigit()
        }
    }
}

struct CheckRow: View {
    let ok: Bool
    let text: String
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: ok ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                .foregroundStyle(ok ? .green : .orange)
            Text(text).foregroundStyle(ok ? .primary : .primary)
        }
        .font(.callout)
    }
}

/// Title and subtitle at the top of each page.
struct PageHeader: View {
    let title: String
    var subtitle: String?
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.system(size: 28, weight: .bold, design: .rounded))
            if let subtitle { Text(subtitle).foregroundStyle(.secondary) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// A scrolling page with the app's margins.
struct Page<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) { content }
                .padding(28)
                .frame(maxWidth: 1100, alignment: .leading)
                .frame(maxWidth: .infinity)
        }
        .background(Color(nsColor: .windowBackgroundColor))
    }
}

extension Date {
    var relative: String { formatted(.relative(presentation: .named)) }
}

struct ServerOnlyNote: View {
    var body: some View {
        Label("À faire sur le Mac mini (demande son mot de passe administrateur).", systemImage: "desktopcomputer")
            .font(.caption).foregroundStyle(.secondary)
    }
}
