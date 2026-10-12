# BorderPixel: Passport Photo (code name PassCheck)

On-device US passport-photo checker for iPhone. Takes or imports a photo, measures it against the
official State Department rules it can measure, says plainly which checks passed, which failed, and
which it could not run, then exports a 2×2-inch / 1200×1200 JPEG. No account, no subscription, no
upload, no AI editing or background replacement — the photo is what the camera saw.

- **Platform:** iOS 16+, iPhone only, SwiftUI, Swift 5.9. Vision + Core Image for the checks;
  StoreKit 2 for the one-time export unlock (`com.appstudio.passcheck.export`).
- **Bundle id:** `com.appstudio.passcheck` · Team `645SRC2PTY` · Home-screen name "BorderPixel".
- **No Mac in the studio.** The project file is generated from `project.yml` by XcodeGen and every
  build, test and upload runs on GitHub Actions (`macos-26`).

## Layout
| Path | What |
|---|---|
| `Sources/Engine/` | Vision analysis, background analyser, live-capture coach, export pipeline |
| `Sources/Rules/PassportRules.swift` | Every threshold, with the rule it comes from |
| `Sources/Models/ComplianceReport.swift` | Rule results → review verdict |
| `Sources/Views/` | One file per screen: Intro → Document type → Capture → Review → Adjust → Export → Done |
| `Sources/Store.swift` | StoreKit 2 purchase / restore |
| `Tests/` | Unit tests (run by CI on every push and PR) |
| `UITests/` | App Store screenshot capture only (manual workflow) |
| `fastlane/` | `beta` lane: certificate, profile, build, upload to TestFlight |

## Workflows
- **iOS CI** (`.github/workflows/ios.yml`) — `build-test` on every push and PR. On a manual run it
  also offers `ship-testflight`, which waits for the owner's approval on the `testflight`
  environment before it touches signing secrets. Build number = the Actions run number.
  Setup and the approval click: `TESTFLIGHT_SETUP.md`.
- **App Store screenshots** (`.github/workflows/screenshots.yml`) — manual; captures the store
  screenshots on a pinned Pro Max simulator and verifies the pixel sizes Apple accepts.

## Rules of the house
- The app never claims a check it did not run. A rule the phone could not measure is shown as
  "confirm yourself", never as passed.
- No photo leaves the device. There is no network code in the app.
- Uploads and App Store submission are always a human's click.
