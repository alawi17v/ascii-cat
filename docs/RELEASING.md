# Releasing

`.github/workflows/release.yml` does the release from `DEVELOPMENT.md` on a
GitHub macOS runner: it builds the universal saver, signs it with your
Developer ID (hardened runtime, secure timestamp), notarizes it, staples the
ticket, zips it, attaches the zip to a GitHub release and updates the cask in
the tap repository `alawi17v/homebrew-ascii-cat`.

## Cutting a release

1. Raise the version in `macos/Resources/Info.plist` (`CFBundleShortVersionString`,
   and `CFBundleVersion` if you like) and in `packaging/homebrew/Casks/ascii-cat.rb`.
   Leave the cask's `sha256` alone: the workflow writes the new one into the tap.
2. Commit, then tag and push:

   ```bash
   git tag v0.2.0
   git push origin v0.2.0
   ```

3. Watch Actions > Release. The workflow stops early if the tag does not
   match both version numbers.

To test the secrets without publishing anything, run the workflow by hand
(Actions > Release > Run workflow). That signs and notarizes the current commit
and keeps the zip as a workflow artifact, but makes no release and leaves the
tap alone.

## One-time setup

### 1. The tap repository

Create the public repository `alawi17v/homebrew-ascii-cat` with at least one
commit (a README is enough). The workflow writes `Casks/ascii-cat.rb` into its
default branch.

### 2. Secrets

Add these under the ascii-cat repository's Settings > Secrets and variables >
Actions > New repository secret. Nobody else needs to see the values.

| Secret | What it is | Where it comes from |
| --- | --- | --- |
| `DEVELOPER_ID_CERT_P12_BASE64` | Your "Developer ID Application" certificate and its private key, exported as a .p12, then base64-encoded | Keychain Access > My Certificates > right-click the certificate > Export… (.p12), then `base64 -i cert.p12 \| pbcopy` |
| `DEVELOPER_ID_CERT_PASSWORD` | The password you set when exporting the .p12 | You choose it during the export |
| `NOTARY_API_KEY_P8_BASE64` | An App Store Connect API key (.p8), base64-encoded | App Store Connect > Users and Access > Integrations > App Store Connect API > Team Keys, "+" with the Developer role; download `AuthKey_XXXX.p8` (only once), then `base64 -i AuthKey_XXXX.p8 \| pbcopy` |
| `NOTARY_API_KEY_ID` | The key's ID (10 characters) | Same page, the Key ID column |
| `NOTARY_API_ISSUER_ID` | Your team's issuer ID (a UUID) | Same page, above the key list |
| `HOMEBREW_TAP_TOKEN` | A fine-grained personal access token that can push to the tap | GitHub > Settings > Developer settings > Fine-grained tokens: repository access only `alawi17v/homebrew-ascii-cat`, permission Contents: Read and write |

If you don't have a Developer ID Application certificate yet, create one at
developer.apple.com > Certificates (it needs a paid Apple Developer Program
membership and the Account Holder role), then install it into your login
keychain before exporting.

The workflow uses its own `GITHUB_TOKEN` to create the release, so that needs
no secret. The signing identity is read from the certificate, so its name is
not a secret either.

## What the workflow runs

Roughly the manual steps, in order:

```bash
make build/check && build/check
make saver SIGN_ID="<Developer ID hash>" SIGN_FLAGS="--options runtime --timestamp"
ditto -c -k --keepParent build/AsciiCat.saver notarize.zip
xcrun notarytool submit notarize.zip --key AuthKey.p8 --key-id … --issuer … --wait
xcrun stapler staple build/AsciiCat.saver
make zip
shasum -a 256 build/AsciiCat.saver.zip
gh release create v<version> build/AsciiCat.saver.zip --generate-notes
# then version and sha256 go into Casks/ascii-cat.rb in the tap and it is pushed
```

The certificate lives in a temporary keychain that is deleted at the end of
the job, and the .p8 key file is removed as soon as notarization finishes.
