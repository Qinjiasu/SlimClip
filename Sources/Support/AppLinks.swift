import Foundation

/// Public links used inside the app and on the paywall.
///
/// These URLs are served by GitHub Pages from this repository's `docs/` folder
/// (`https://github.com/Qinjiasu/SlimClip`). The same two URLs must also be
/// filled into App Store Connect (Privacy Policy URL + Support URL).
enum AppLinks {
    static let privacyPolicy = URL(string: "https://qinjiasu.github.io/SlimClip/privacy-policy.html")!
    static let support = URL(string: "https://qinjiasu.github.io/SlimClip/support.html")!
    /// Apple's standard EULA, which applies when you don't supply a custom one.
    static let terms = URL(string: "https://www.apple.com/legal/internet-services/itunes/dev/stdeula/")!

    /// The developer's public X account, kept in the app so it is always one tap away.
    static let xProfile = URL(string: "https://x.com/Qgg1688")!
    static let xHandle = "@Qgg1688"

    static let supportEmailAddress = "gegesuiyuan@gmail.com"
    static let supportEmail = URL(string: "mailto:gegesuiyuan@gmail.com?subject=SlimClip%20support")!
}
