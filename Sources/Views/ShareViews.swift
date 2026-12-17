import SwiftUI
import UIKit

/// What the small "look what this did" card says, both on screen and as a shared image.
struct ShareCardContent: Equatable {
    var eyebrow: String = ShareText.cardEyebrow
    /// The win, in as few words as possible: "62% smaller", "Watermark gone".
    var stat: String
    /// One line of detail: "21.3 MB saved on this iPhone".
    var note: String
    var symbol: String = "bolt.fill"
}

// MARK: - The card

/// A lightweight card the user can send to a friend. It is drawn from plain strings, so
/// it renders the same on screen and as a PNG.
struct ShareCardView: View {
    let content: ShareCardContent

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: content.symbol)
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(SCTheme.ink)
                    .frame(width: 26, height: 26)
                    .background(Circle().fill(.white))
                Text(content.eyebrow)
                    .font(.system(size: 15, weight: .heavy, design: .rounded))
                    .foregroundStyle(.white)
                Spacer(minLength: 0)
                Text(L10n.t("On-device"))
                    .font(.system(size: 10, weight: .bold, design: .rounded))
                    .foregroundStyle(.white.opacity(0.9))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Capsule().fill(.white.opacity(0.22)))
            }

            Spacer(minLength: 14)

            Text(content.stat)
                .font(.system(size: 40, weight: .black, design: .rounded))
                .foregroundStyle(.white)
                .lineLimit(2)
                .minimumScaleFactor(0.55)

            Text(content.note)
                .font(.system(size: 14, weight: .semibold, design: .rounded))
                .foregroundStyle(.white.opacity(0.92))
                .padding(.top, 6)

            Spacer(minLength: 16)

            Rectangle()
                .fill(.white.opacity(0.28))
                .frame(height: 1)

            VStack(alignment: .leading, spacing: 3) {
                Text(ShareText.cardCallToAction)
                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white.opacity(0.95))
                Text(ShareText.cardFootline)
                    .font(.system(size: 10, weight: .medium, design: .rounded))
                    .foregroundStyle(.white.opacity(0.8))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            .padding(.top, 10)
        }
        .padding(20)
        .frame(width: 320, height: 400, alignment: .leading)
        .background(
            ZStack {
                SCTheme.brandGradient
                // A soft glow so the card reads as a photo, not a swatch.
                Circle()
                    .fill(.white.opacity(0.16))
                    .frame(width: 260, height: 260)
                    .offset(x: 120, y: -160)
            }
        )
        .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
    }
}

/// Renders the card above into a PNG the share sheet can hand to WeChat, Messages, AirDrop…
@MainActor
func renderShareCard(_ content: ShareCardContent) -> UIImage? {
    let renderer = ImageRenderer(content: ShareCardView(content: content))
    renderer.scale = 3
    renderer.isOpaque = false
    return renderer.uiImage
}

// MARK: - System share sheet

/// Wraps `UIActivityViewController` for the one case `ShareLink` cannot cover: sharing a
/// picture that only exists once the button is pressed.
struct ActivitySheet: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

struct SharePayload: Identifiable {
    let id = UUID()
    let items: [Any]
}

// MARK: - Result share block

/// The loud, friendly "you just saved something — show it" panel under a finished result.
///
/// Sharing is always optional and unlocks nothing; the win is already the user's.
struct ResultShareBlock: View {
    let stat: String
    let note: String
    let message: String
    let subject: String
    /// The finished file. When nil the card image is the shareable thing.
    var fileURL: URL?
    var card: ShareCardContent?
    var onShared: (() -> Void)?

    @State private var payload: SharePayload?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(stat)
                        .font(.system(size: 19, weight: .bold, design: .rounded))
                        .foregroundStyle(.primary)
                    Text(note)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                Image(systemName: "sparkles")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(SCTheme.accent)
            }

            HStack(spacing: 10) {
                if let fileURL {
                    ShareLink(item: fileURL, subject: Text(subject), message: Text(message)) {
                        Label(L10n.t("Share"), systemImage: "square.and.arrow.up.fill")
                    }
                    .buttonStyle(PrimaryButtonStyle())
                    .simultaneousGesture(TapGesture().onEnded { onShared?() })
                } else {
                    Button {
                        shareCard()
                    } label: {
                        Label(L10n.t("Share"), systemImage: "square.and.arrow.up.fill")
                    }
                    .buttonStyle(PrimaryButtonStyle())
                }

                if card != nil, fileURL != nil {
                    Button {
                        shareCard()
                    } label: {
                        Label(L10n.t("Card"), systemImage: "rectangle.on.rectangle")
                    }
                    .buttonStyle(SecondaryButtonStyle())
                }
            }

            Text(L10n.t("Sharing is optional — it never unlocks anything."))
                .font(.caption2)
                .foregroundStyle(.tertiary)
        }
        .padding(16)
        .background(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .fill(SCTheme.accent.opacity(0.09))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .strokeBorder(SCTheme.accent.opacity(0.28), lineWidth: 1)
        )
        .sheet(item: $payload) { item in
            ActivitySheet(items: item.items)
        }
    }

    @MainActor
    private func shareCard() {
        guard let card else {
            if let fileURL {
                payload = SharePayload(items: [fileURL, message])
            }
            return
        }
        guard let image = renderShareCard(card) else { return }
        payload = SharePayload(items: [image, message])
    }
}

// MARK: - Soft suggestion after the first save

/// Shown once, inline, after the first successful save. Not a modal, not a gate.
struct SharePromptCard: View {
    let onDismiss: () -> Void
    @EnvironmentObject private var share: ShareCoach

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "hand.wave.fill")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(SCTheme.accent)
                Text(L10n.t("Glad it worked?"))
                    .font(.system(size: 15, weight: .semibold, design: .rounded))
                Spacer(minLength: 0)
            }

            Text(L10n.t("If SlimClip saved you a step, pass it on to someone who needs it — that's all the marketing a $0.99 app gets."))
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 10) {
                ShareLink(item: ShareText.appURL, subject: Text(ShareText.appSubject), message: Text(ShareText.appMessage)) {
                    Label(L10n.t("Share with a friend"), systemImage: "square.and.arrow.up")
                }
                .buttonStyle(PrimaryButtonStyle())
                .simultaneousGesture(TapGesture().onEnded { share.noteShared() })

                Button {
                    share.dismissPrompt()
                    onDismiss()
                } label: {
                    Text(L10n.t("Maybe later"))
                        .font(.system(size: 15, weight: .semibold, design: .rounded))
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 14)
                        .background(
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .fill(Color.primary.opacity(0.06))
                        )
                }
                .buttonStyle(.plain)
            }
        }
        .padding(16)
        .background(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .fill(SCTheme.card)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .strokeBorder(SCTheme.hairline.opacity(0.5), lineWidth: 0.5)
        )
    }
}
