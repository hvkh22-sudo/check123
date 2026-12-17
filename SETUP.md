# Setup — what is already done, and the one thing that is not automated

Everything in this file used to be a to-do list for the first cloud build. It is all done:

- Apple Developer Program enrolled; Team ID `645SRC2PTY` is in `project.yml`.
- Repository `hvkh22-sudo/check123` exists; every push and pull request builds and runs the unit
  tests on GitHub Actions (`macos-26`, XcodeGen). No Mac is involved anywhere.
- App Store Connect API key and the three `testflight` environment secrets are in place.
- Export compliance is declared in the build (`ITSAppUsesNonExemptEncryption = NO`).

## Shipping a build
`TESTFLIGHT_SETUP.md` — Run workflow, then **Review deployments → Approve**. Both clicks are the
owner's; nothing is uploaded without them, and App Store submission is always done by hand in
App Store Connect.

## Working without a Mac
- Code is authored anywhere; the compiler is CI. A failing build surfaces its errors as annotations
  on the run page.
- Changes go through a pull request so `build-test` has run before they reach `main`.
- The one local tool is `AUTO-PUSH.bat` on the owner's PC, which pushes the local working copy
  to GitHub; it must be running for pushes made from the studio to arrive.

## Cost
- Apple Developer: $99/yr.
- GitHub Actions: macOS minutes are billed at 10×; a build-test run is about 10 minutes, a ship
  about 20. The screenshot workflow is manual for the same reason.
