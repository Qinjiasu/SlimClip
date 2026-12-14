# SlimClip

A zero-backend iOS 17+ SwiftUI app that compresses videos, turns Live Photos into videos or GIFs, and strips GPS/camera metadata from photos — **all on device**. No account, no server, no analytics.

| | |
|---|---|
| Bundle ID | `com.qgg.slimclip` |
| Deployment target | iOS 17.0 |
| Swift | 5.9 |
| Project generator | XcodeGen (`project.yml`) |
| In-app purchases | `com.qgg.slimclip.pro.lifetime` — $0.99 one-time unlock (no subscription) |
| Free tier | 2 runs per day, reset at local midnight |

## Quick start

```bash
brew install xcodegen
cd SlimClip
xcodegen generate
open SlimClip.xcodeproj
```

Then pick your Team in **Signing & Capabilities** and run on an iPhone (the simulator has no real photo library or Live Photos).

## Features

- **Compress** — `AVAssetExportSession` with three presets (1080p / 720p / 480p), live progress, before/after size bars, save to Photos or share.
- **Live** — exports the paired video of a Live Photo via `PHAssetResourceManager`, or samples frames with `AVAssetImageGenerator` into a looping GIF through `CGImageDestination`.
- **Privacy** — reads EXIF/GPS/TIFF/IPTC with `CGImageSource`, then rewrites the pixels as a fresh JPEG that keeps only orientation and colour profile.
- **Paywall** — StoreKit 2 with `Transaction.updates` listening, restore, and a local `SlimClip.storekit` configuration so IAP works in Xcode without App Store Connect.

## Before submitting

The metadata is already real: Bundle ID `com.qgg.slimclip`, support email `gegesuiyuan@gmail.com`, Pages URLs under `https://qinjiasu.github.io/SlimClip/`, and the developer's X account `@Qgg1688` in Settings › Follow.

1. Create the single non-consumable `com.qgg.slimclip.pro.lifetime` in App Store Connect at **$0.99** (US price point).
2. Paste `https://qinjiasu.github.io/SlimClip/privacy-policy.html` and `https://qinjiasu.github.io/SlimClip/support.html` into App Store Connect (Privacy Policy URL + Support URL).
3. Sign with the team from the Apple Developer Program account, then archive and upload.

GitHub Actions (`.github/workflows/build.yml`) builds the project on `macos-15` on every push, so CI proves the project compiles before archiving.

Full step-by-step (in Chinese): **[APP_STORE_GUIDE.md](APP_STORE_GUIDE.md)**.

## Privacy

The app never opens a network connection. Photo access is used only for the item the user picks; saving uses *Add Photos Only*. See `docs/privacy-policy.html`.
