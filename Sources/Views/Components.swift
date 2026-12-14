import SwiftUI

// MARK: - Card

struct PanelCard<Content: View>: View {
    private let padding: CGFloat
    private let content: Content

    init(padding: CGFloat = 18, @ViewBuilder content: () -> Content) {
        self.padding = padding
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            content
        }
        .padding(padding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .fill(SCTheme.card)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .strokeBorder(SCTheme.hairline.opacity(0.45), lineWidth: 0.5)
        )
    }
}

// MARK: - Text

struct SectionTitle: View {
    let title: String
    let subtitle: String?

    init(_ title: String, subtitle: String? = nil) {
        self.title = title
        self.subtitle = subtitle
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.system(size: 15, weight: .semibold, design: .rounded))
            if let subtitle {
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct MetricRow: View {
    let label: String
    let value: String
    var highlighted: Bool = false

    var body: some View {
        HStack {
            Text(label)
                .font(.subheadline)
                .foregroundStyle(.secondary)
            Spacer(minLength: 12)
            Text(value)
                .font(.system(size: 15, weight: .semibold, design: .rounded))
                .foregroundStyle(highlighted ? SCTheme.accent : .primary)
                .monospacedDigit()
        }
    }
}

// MARK: - Buttons

struct PrimaryButtonStyle: ButtonStyle {
    var enabled: Bool = true

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 16, weight: .semibold, design: .rounded))
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 15)
            .background(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(enabled
                          ? AnyShapeStyle(SCTheme.brandGradient)
                          : AnyShapeStyle(Color.gray.opacity(0.35)))
            )
            .opacity(configuration.isPressed ? 0.85 : 1)
            .scaleEffect(configuration.isPressed ? 0.985 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

struct SecondaryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 16, weight: .semibold, design: .rounded))
            .foregroundStyle(SCTheme.accent)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 14)
            .background(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(SCTheme.accent.opacity(0.12))
            )
            .opacity(configuration.isPressed ? 0.7 : 1)
    }
}

// MARK: - Segmented pills

struct SegmentedPills: View {
    let titles: [String]
    @Binding var index: Int

    var body: some View {
        HStack(spacing: 5) {
            ForEach(titles.indices, id: \.self) { offset in
                Button {
                    withAnimation(.snappy(duration: 0.18)) { index = offset }
                } label: {
                    Text(titles[offset])
                        .font(.system(size: 13, weight: .semibold, design: .rounded))
                        .foregroundStyle(offset == index ? Color.white : Color.secondary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 9)
                        .background(
                            RoundedRectangle(cornerRadius: 11, style: .continuous)
                                .fill(offset == index
                                      ? AnyShapeStyle(SCTheme.brandGradient)
                                      : AnyShapeStyle(Color.clear))
                        )
                }
                .buttonStyle(.plain)
            }
        }
        .padding(5)
        .background(
            RoundedRectangle(cornerRadius: 15, style: .continuous)
                .fill(Color.primary.opacity(0.05))
        )
    }
}

// MARK: - Size comparison

struct SizeCompareBar: View {
    let originalBytes: Int64
    let newBytes: Int64

    var body: some View {
        VStack(spacing: 9) {
            bar(title: L10n.t("Original"), bytes: originalBytes, fraction: 1, tint: Color.primary.opacity(0.22))
            bar(title: "SlimClip", bytes: newBytes, fraction: newFraction, tint: SCTheme.accent)
        }
    }

    private var newFraction: CGFloat {
        guard originalBytes > 0 else { return 1 }
        let ratio = Double(newBytes) / Double(originalBytes)
        return max(0.05, min(1, CGFloat(ratio)))
    }

    private func bar(title: String, bytes: Int64, fraction: CGFloat, tint: Color) -> some View {
        HStack(spacing: 10) {
            Text(title)
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
                .frame(width: 62, alignment: .leading)
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(Color.primary.opacity(0.07))
                    Capsule()
                        .fill(tint)
                        .frame(width: max(6, proxy.size.width * fraction))
                }
            }
            .frame(height: 10)
            Text(FileStore.formatted(bytes))
                .font(.caption.weight(.semibold))
                .monospacedDigit()
                .frame(width: 68, alignment: .trailing)
        }
    }
}

// MARK: - Banner

struct InfoBanner: View {
    enum Kind {
        case success
        case warning

        var tint: Color {
            switch self {
            case .success: return SCTheme.accent
            case .warning: return .orange
            }
        }

        var icon: String {
            switch self {
            case .success: return "checkmark.circle.fill"
            case .warning: return "exclamationmark.triangle.fill"
            }
        }
    }

    let kind: Kind
    let text: String

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: kind.icon)
                .font(.system(size: 13, weight: .semibold))
            Text(text)
                .font(.footnote)
                .fixedSize(horizontal: false, vertical: true)
        }
        .foregroundStyle(kind.tint)
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(kind.tint.opacity(0.10))
        )
    }
}

// MARK: - Overlay

struct ProcessingOverlay: View {
    let title: String
    let progress: Double

    private var clamped: Double {
        min(max(progress, 0), 1)
    }

    var body: some View {
        ZStack {
            Color.black.opacity(0.35)
                .ignoresSafeArea()
            VStack(spacing: 14) {
                Text("\(Int(clamped * 100))%")
                    .font(.system(size: 34, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(.primary)
                ProgressView(value: clamped)
                    .progressViewStyle(.linear)
                    .tint(SCTheme.accent)
                    .frame(width: 190)
                Text(title)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 220)
            }
            .padding(26)
            .background(
                RoundedRectangle(cornerRadius: 24, style: .continuous)
                    .fill(.regularMaterial)
            )
        }
        .transition(.opacity)
    }
}
