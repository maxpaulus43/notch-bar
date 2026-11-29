---
name: macos-app-release
description: Build, code-sign, Apple-notarize, and distribute native macOS .app bundles via GitHub Releases, GitHub Actions, and a Homebrew Cask tap. Use this skill whenever the user wants to package a Swift/macOS app into a .app bundle, set up Developer ID signing or notarization, fix Gatekeeper or TCC permission resets across rebuilds, create a GitHub Actions macOS release workflow, or publish/update a Homebrew Cask tap — even if they only mention "release my mac app", "ship via brew", "notarize", or "fix signing/permissions".
---

# macOS App Release & Homebrew Cask Distribution

End-to-end playbook for turning a Swift/AppKit macOS project into a signed, Apple-notarized `.app` distributed through GitHub Releases and a Homebrew Cask tap — with zero leaked secrets.

## 1. Bundle & Sign (`scripts/bundle.sh`)

Package a proper `.app` bundle (not a bare SwiftPM binary) so macOS TCC (Screen Recording, Accessibility) and `SMAppService` (Launch at Login) have a stable `CFBundleIdentifier` and code signature.

- **Icon:** Generate a `.iconset` (16–1024px) and compile with `iconutil -c icns` into `Contents/Resources/<AppName>.icns`, referenced by `CFBundleIconFile` in `Info.plist`.
- **Signing priority:** Prefer `Developer ID Application:` (with `--options runtime --timestamp`, required for Apple notarization), then `Apple Development:` (keeps TCC permissions alive across local rebuilds), and fall back to ad-hoc `-` for contributors without a cert:
  ```bash
  SIGN_ID="${SIGN_IDENTITY:-$(security find-identity -v -p codesigning | awk -F'"' '/Developer ID Application:/ {print $2; exit}')}"
  if [[ -z "${SIGN_ID}" ]]; then
      SIGN_ID="$(security find-identity -v -p codesigning | awk -F'"' '/Apple Development:/ {print $2; exit}')"
  fi
  SIGN_ID="${SIGN_ID:--}"

  if [[ "${SIGN_ID}" == Developer\ ID\ Application:* ]]; then
      codesign --force --deep --options runtime --timestamp --sign "${SIGN_ID}" "${OUT_DIR}"
  else
      codesign --force --deep --sign "${SIGN_ID}" "${OUT_DIR}"
  fi
  ```
- **Why ad-hoc breaks permissions:** Each ad-hoc build gets a new CDHash, so macOS TCC silently rejects the old System Settings toggle even though it still looks switched ON. Reset stale entries with `tccutil reset All <bundle-id>` *while the `.app` is still on disk* (deleting the `.app` first causes `OSStatus -10814`).

## 2. Developer ID Certificate & Keychain Gotchas

- **Xcode "Account Holder" error:** Xcode's Manage Certificates UI often shows `Admin` for Individual Account Holders and refuses to create a `Developer ID Application` cert. Create it on the web portal instead:
  1. Keychain Access → Certificate Assistant → Request a Certificate From a Certificate Authority → **Saved to disk**.
  2. Upload the `.certSigningRequest` at `developer.apple.com/account/resources/certificates/add` under **Developer ID Application** (verify the right team is selected).
- **Double-clicking `.cer` fails with `Error: -25294`:** macOS defaults double-click imports to the read-only iCloud keychain. Import directly into the login keychain:
  ```bash
  security import ~/Downloads/developerID_application.cer -k ~/Library/Keychains/login.keychain-db
  security find-identity -v -p codesigning
  ```
- **Never export `.p12` with `security export -k login.keychain-db`:** That exports *every* identity in the login keychain (including unrelated work/distribution certs). Always have the user export only the single `Developer ID Application` cert+key from Keychain Access → **My Certificates** → right-click → **Export…**.

## 3. Local Notarization & Stapling

One-time setup (user runs in their own terminal with an App-Specific Password from `account.apple.com`):
```bash
xcrun notarytool store-credentials "<profile-name>" \
  --apple-id "<apple-id>" \
  --team-id "<team-id>"
```

Notarize, staple, verify, and re-zip:
```bash
ditto -c -k --keepParent build/App.app tmp/App.zip
xcrun notarytool submit tmp/App.zip --keychain-profile "<profile-name>" --wait
xcrun stapler staple build/App.app
spctl -a -vv build/App.app   # must report: accepted, source=Notarized Developer ID

# Re-zip the STAPLED .app before computing SHA256 or uploading — otherwise the zip lacks the stapled ticket.
rm -f tmp/App.zip
ditto -c -k --keepParent build/App.app tmp/App.zip
shasum -a 256 tmp/App.zip
```
Always use `ditto -c -k --keepParent` rather than `zip` so macOS bundle metadata, symlinks, and extended attributes stay intact.

## 4. GitHub Actions Release Pipeline (`.github/workflows/release.yml`)

Trigger on `push: tags: ["v*"]` on `macos-15` (Apple Silicon).

Required repository secrets:
- `DEVELOPER_ID_CERT_P12` — base64-encoded `.p12` of *only* the Developer ID Application cert + private key
- `DEVELOPER_ID_CERT_PASSWORD` — export password for that `.p12`
- `APPLE_ID` — Apple ID email
- `APPLE_TEAM_ID` — 10-character Team ID
- `APPLE_APP_SPECIFIC_PASSWORD` — app-specific password for `notarytool`
- `HOMEBREW_TAP_TOKEN` — fine-grained GitHub PAT with `Contents: Read and write` scoped *only* to `<owner>/homebrew-tap`

**Security rule:** Never print, echo, or pass private keys or passwords through agent logs or git history. Have the user upload sensitive secrets directly in their own terminal (`gh secret set <NAME>` reads stdin without echoing) and shred the temporary `.p12` (`rm -P`).

Key CI keychain steps (needed so `codesign` doesn't hang waiting for a GUI prompt on the headless runner):
```bash
KEYCHAIN_PATH="$RUNNER_TEMP/build.keychain-db"
KEYCHAIN_PASS="$(openssl rand -hex 24)"
CERT_PATH="$RUNNER_TEMP/cert.p12"

printf '%s' "$DEVELOPER_ID_CERT_P12" | base64 --decode > "$CERT_PATH"
security create-keychain -p "$KEYCHAIN_PASS" "$KEYCHAIN_PATH"
security set-keychain-settings -lut 21600 "$KEYCHAIN_PATH"
security unlock-keychain -p "$KEYCHAIN_PASS" "$KEYCHAIN_PATH"
security import "$CERT_PATH" -P "$DEVELOPER_ID_CERT_PASSWORD" -A -t cert -f pkcs12 -k "$KEYCHAIN_PATH"
security set-key-partition-list -S apple-tool:,apple:,codesign: -s -k "$KEYCHAIN_PASS" "$KEYCHAIN_PATH"
security list-keychains -d user -s "$KEYCHAIN_PATH" login.keychain-db
rm -f "$CERT_PATH"
```

After `VERSION="${GITHUB_REF_NAME#v}" ./scripts/bundle.sh`, notarize with `--apple-id`, `--team-id`, `--password`, staple, verify with `spctl -a -vv`, re-zip, compute `SHA256`, publish via `gh release create`, and push the updated cask to `<owner>/homebrew-tap`.

## 5. Homebrew Cask Tap (`<owner>/homebrew-tap/Casks/<app>.rb`)

```ruby
cask "<app-slug>" do
  version "0.2.2"
  sha256 "<sha256-of-stapled-zip>"

  url "https://github.com/<owner>/<repo>/releases/download/v#{version}/<AppName>.zip"
  name "<AppName>"
  desc "<Short description>"
  homepage "https://github.com/<owner>/<repo>"

  depends_on macos: ">= :sequoia"
  depends_on arch: :arm64

  app "<AppName>.app"
end
```

Users install with `brew install --cask <owner>/tap/<app-slug>` (no `--no-quarantine` needed once notarized).

## 6. Security Hardening

Apply these cheap guardrails to the app repo and `<owner>/homebrew-tap` before shipping publicly:

1. **Pin third-party GitHub Actions to full commit SHAs** (e.g. `uses: actions/checkout@11d5960a326750d5838078e36cf38b85af677262 # v4.4.0`) so a compromised mutable tag cannot steal signing secrets.
2. **Gate release secrets behind a `release` GitHub Environment** with the repo owner as a required reviewer (`environment: release` on the release job), and store signing/notarization/tap secrets as environment secrets (`gh secret set NAME --env release`) instead of repo-wide secrets so unapproved runs cannot read them.
3. **Restrict `v*` release tags with a GitHub tag ruleset** (`target: tag`, `refs/tags/v*`, `creation`/`update`/`deletion` rules with repository admin bypass) so only the owner can create, update, or delete release tags.
4. **Enable Secret Scanning and Push Protection** on both the app repo and `<owner>/homebrew-tap` (`PATCH /repos/<owner>/<repo>` with `security_and_analysis.secret_scanning` and `secret_scanning_push_protection` enabled).
5. **Protect `main` on `<owner>/homebrew-tap`** (ruleset blocking deletion and non-fast-forward force-pushes) so the cask history cannot be silently rewritten.
6. **Least-privilege credentials & backups:** scope `HOMEBREW_TAP_TOKEN` to `Contents: Read and write` on `<owner>/homebrew-tap` only with an expiration date, set a calendar reminder to rotate the Apple app-specific password, and store a backup copy of the exported Developer ID `.p12` + passphrase in a password manager (never in git or cloud drive).

## 7. Safe Release Routine

1. Bump the default `VERSION` in `scripts/bundle.sh`, commit, and push `main`.
2. Tag and push:
   ```bash
   git tag vX.Y.Z && git push origin vX.Y.Z
   ```
3. Approve the `release` environment deployment gate in GitHub Actions and watch the run (`gh run watch <run-id> --exit-status`).
4. Verify the CI log shows `spctl -a -vv` → `accepted` and `source=Notarized Developer ID`.
5. Verify `Casks/<app-slug>.rb` in `<owner>/homebrew-tap` has the matching `version` and `sha256` from the release run.
6. Test locally: `brew upgrade --cask <app-slug>`.

## 8. Footguns

- **Never reuse or move a published tag:** Homebrew caches downloads by version URL and checks `sha256`; moving a published `v*` tag causes checksum mismatches for users and breaks provenance. Always bump to the next patch version instead.
- **Never add `set -x` or `echo` secrets in CI:** `set -x` expands variables into logs before masking can catch derived values, and echoing encoded/decoded secrets risks leaking your Developer ID key.
- **Never paste secrets into AI chats:** Always pipe credentials directly into `gh secret set NAME --env release` from your own terminal and shred temporary `.p12` files (`rm -P`).
