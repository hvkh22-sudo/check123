# TestFlight setup — hand this to whoever helps (≈30 min, one time)

The PassCheck app is **built and passing CI** in the repo **github.com/hvkh22-sudo/check123**.
The code + fastlane + a manual "ship-testflight" GitHub Actions job are all ready. What's left is the
one-time signing setup below. Everything after that is one click to ship builds.

Accounts already set up: Apple Developer active (Team ID **645SRC2PTY**); GitHub repo exists; app bundle id **com.appstudio.passcheck**.

## Step 1 — App Store Connect API key
1. appstoreconnect.apple.com → **Users and Access** → **Integrations** tab → **App Store Connect API** (Team Keys).
2. **Generate API Key** → name "CI", **Access: App Manager** → Generate.
3. Note the **Key ID** and the **Issuer ID** (top of the Keys page).
4. **Download the .p8 file** (only downloadable once — keep it).

## Step 2 — Add 3 protected GitHub Environment secrets
In **github.com/hvkh22-sudo/check123 → Settings → Environments → testflight → Environment secrets**, add the values yourself:
- `ASC_KEY_ID` = the Key ID
- `ASC_ISSUER_ID` = the Issuer ID
- `ASC_KEY_P8` = the **base64** of the .p8 file. Get it with, in a terminal:
  - macOS/Linux: `base64 -i AuthKey_XXXX.p8 | tr -d '\n'`
  - Windows PowerShell: `[Convert]::ToBase64String([IO.File]::ReadAllBytes("AuthKey_XXXX.p8"))`
  Paste the resulting string directly as the Environment secret value.

**Never send the `.p8` file, its contents, its base64 value, the Key ID, the Issuer ID, or any GitHub secret through AI chat, email, source control, or project documentation.** Keep the original `.p8` in an owner-controlled password manager or encrypted vault, and remove unsecured temporary copies after verifying the protected Environment secret.

## Step 3 — Run the upload (two clicks, both by the owner)
1. GitHub repo → **Actions** tab → **iOS CI** workflow → **Run workflow** (main branch).
   `build-test` runs first (≈10 min, no secrets).
2. When it passes, the run shows **"ship-testflight — waiting for approval"**. Open the run →
   **Review deployments** → tick **testflight** → **Approve and deploy**. Nothing is signed or
   uploaded until this click; it is the owner's gate, and the `testflight` environment is configured
   so only the owner can approve.
3. `ship-testflight` then creates a distribution certificate and provisioning profile with the API key,
   builds, and uploads. The build number is the Actions run number, so it never repeats.

Before you run it: the app record must already exist in App Store Connect (an API key cannot create
one), and the bundle id `com.appstudio.passcheck` must be registered in Apple Developer → Identifiers.
Both are one-time.

## Step 4 — On the App Store Connect side
- The build appears under **TestFlight** after processing (~5–15 min). Export compliance is already
  answered in the build (`ITSAppUsesNonExemptEncryption = NO`), so no prompt should appear.
- Add the owner's Apple ID as an **internal tester**; install **TestFlight** on the iPhone and accept the invite.

## If the upload job fails
The raw fastlane log is withheld from the public Actions log on purpose. The job prints a **category**
instead; look it up here:
- **certificate-limit** — Apple allows a few distribution certificates per team and each ship creates
  one. The job never revokes anything itself. Go to developer.apple.com → **Certificates** → revoke the
  stale "Apple Distribution" entries made by CI (never one that a Mac still uses), then approve a
  re-run. Long-term fix: a stable signing identity in a secret store (`fastlane match`).
- **bundle-id** — register `com.appstudio.passcheck` under Identifiers; CI will not create it.
- **authentication** — one of the three environment secrets is wrong or the API key was revoked.
  Re-create the key (Step 1) and re-add all three secrets.
- **build-number** — the run number was already used (only possible after a manual upload). Re-run.
- **app-store-validation** — Apple rejected the binary itself; the fastlane log on the runner is gone,
  so re-run once, then raise it in the studio chat with the run link.
- **provisioning-profile / xcode-scheme-or-build / ruby-or-fastlane-startup** — a config problem;
  raise it in the studio chat with the run link.

Paste the run link (and the category) into the studio chat; the app agent fixes the config and you re-run.
