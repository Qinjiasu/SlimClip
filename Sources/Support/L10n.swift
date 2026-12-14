import Foundation

/// Single entry point for every user-facing string in SlimClip.
///
/// The English text doubles as the lookup key in `Localizable.strings`, so a key
/// that has no translation yet still falls back to readable English instead of an
/// empty label. Simplified Chinese lives in `zh-Hans.lproj`, English in `en.lproj`.
///
/// Using a helper everywhere (instead of `Text("literal")`) keeps strings that
/// travel through `String` variables — section subtitles, status lines, error
/// messages — localised too, because those are never looked up automatically.
enum L10n {
    /// Looks up `key` in the current language's `Localizable.strings`.
    static func t(_ key: String) -> String {
        NSLocalizedString(key, tableName: nil, bundle: .main, value: key, comment: "")
    }

    /// Looks up a key that carries `%ld` / `%@` placeholders and fills it in.
    static func f(_ key: String, _ args: CVarArg...) -> String {
        String(format: t(key), arguments: args)
    }
}
