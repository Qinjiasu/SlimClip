import Foundation

/// The words that travel with a shared file or with the app itself.
///
/// Nothing here unlocks anything: sharing is always optional. The text is a plain
/// summary of what just happened plus a link, so a friend who receives it can see why it
/// was worth sending.
enum ShareText {
    static let appLink = "https://qinjiasu.github.io/SlimClip/"
    static let handle = "@Qgg1688"
    static var appURL: URL { URL(string: appLink) ?? AppLinks.support }

    /// Shared from Settings and from the soft suggestion after the first save.
    static var appMessage: String {
        L10n.f("SlimClip — videos slimmer, watermarks gone, photo metadata clean, all on the iPhone. $0.99 once, no account, nothing uploaded.\n%@\nby %@ on X", appLink, handle)
    }

    static var appSubject: String {
        L10n.t("SlimClip — a tiny on-device media toolkit")
    }

    static func compression(savedText: String, percent: Int) -> String {
        L10n.f("SlimClip shrank this video by %ld%% (saved %@) right on the iPhone. Nothing was uploaded.", percent, savedText) + "\n" + footer
    }

    static func photoErase(width: Int, height: Int) -> String {
        L10n.f("Watermark removed from a %ld × %ld photo with SlimClip — done locally, nothing uploaded.", width, height) + "\n" + footer
    }

    static func videoErase(durationText: String) -> String {
        L10n.f("Watermark removed from a %@ video with SlimClip — frame by frame on the iPhone, nothing uploaded.", durationText) + "\n" + footer
    }

    static func privacy(fields: Int) -> String {
        L10n.f("SlimClip stripped %ld hidden fields (GPS, camera, date) from a photo without uploading it anywhere.", fields) + "\n" + footer
    }

    static var footer: String {
        L10n.f("%@  ·  by %@ on X", appLink, handle)
    }

    // MARK: Card

    /// Text drawn inside the small "share card" image on a result screen.
    static var cardEyebrow: String { "SlimClip" }
    static var cardFootline: String { L10n.f("%@  ·  %@", appLink, handle) }
    static var cardCallToAction: String { L10n.t("Free to try · $0.99 once for everything") }
}
