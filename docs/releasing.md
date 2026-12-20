# Releasing Islet

Releases are built by the [Release workflow](../.github/workflows/release.yml), without an Apple Developer account. Pushing a tag such as `v0.2.0` builds Islet, signs it with the project's self-signed certificate, and drafts a GitHub release with:

- `Islet-<version>.dmg`, the download for new users,
- `Islet-<version>.zip`, the archive Sparkle installs for existing users,
- `appcast.xml`, the update feed that installed copies read from the latest release,
- `SHA256SUMS.txt`.

Islet isn't notarized, so macOS blocks the first launch of a download until the user clicks Open Anyway under System Settings › Privacy & Security (see the README). Updates installed by Sparkle open without that step. Because every release is signed with the same certificate, macOS keeps the permissions users granted, such as calendar access, across updates.

## One-time setup

1. **Signing certificate.** Create a self-signed code signing certificate and export it with its key as a `.p12` file (`openssl` asks for the file's password):

   ```sh
   /usr/bin/openssl req -x509 -newkey rsa:2048 -nodes -days 7300 -subj "/CN=Islet Self-Signed" \
     -keyout islet-signing.key -out islet-signing.crt \
     -addext "keyUsage=critical,digitalSignature" -addext "extendedKeyUsage=critical,codeSigning"
   /usr/bin/openssl pkcs12 -export -inkey islet-signing.key -in islet-signing.crt -name "Islet Self-Signed" -out islet-signing.p12
   ```

   Keep the `.p12` file and its password somewhere safe, such as a password manager, and delete the other files. Sign every release with this certificate: with a new one, macOS asks users for their permissions again. The workflow finds it by its name, `Islet Self-Signed` (`SIGNING_IDENTITY`).
2. **Sparkle keys.** Run `./bin/generate_keys` from [Sparkle](https://github.com/sparkle-project/Sparkle/releases) (after a build, it's also in `DerivedData/SourcePackages/artifacts/sparkle/Sparkle/bin/`). It stores a private key in your keychain and prints the public key. Put the public key into `SPARKLE_PUBLIC_KEY` in the [Release workflow](../.github/workflows/release.yml) and commit it. Only release builds get it: Debug builds and builds from source don't check for updates. Export the private key with `./bin/generate_keys -x sparkle-private-key` for the next step, then delete the file. Keep the key in your keychain (or another safe place): without it, existing installs can't be updated anymore.
3. **Repository secrets.** Under Settings › Secrets and variables › Actions, add:

   | Secret | Value |
   | --- | --- |
   | `SIGNING_CERTIFICATE` | The `.p12` file as base64: `base64 -i islet-signing.p12 \| pbcopy` |
   | `SIGNING_CERTIFICATE_PASSWORD` | The password of the `.p12` file |
   | `SPARKLE_PRIVATE_KEY` | The contents of `sparkle-private-key` from step 2 |

   With the GitHub CLI: `base64 -i islet-signing.p12 | gh secret set SIGNING_CERTIFICATE`, `gh secret set SIGNING_CERTIFICATE_PASSWORD` and `gh secret set SPARKLE_PRIVATE_KEY < sparkle-private-key`.

4. **Dry run.** Run the workflow from Actions › Release › Run workflow. It builds and signs without publishing anything and keeps the files as a workflow artifact for a week. Download the DMG with a browser, open it and launch Islet: macOS should block it once, and open it after you click Open Anyway.

## Each release

1. Set `MARKETING_VERSION` in `project.yml` to the new version and merge that change into `main`. The build number is the number of commits on `main`, so it always increases.
2. Tag the merge commit and push the tag:

   ```sh
   git tag v0.2.0
   git push origin v0.2.0
   ```

   The workflow refuses to run when the tag doesn't match `MARKETING_VERSION`.
3. Open the drafted release on GitHub, edit the generated notes, and publish it. Publishing makes its `appcast.xml` the feed that installed copies check, so they offer the update within a day.
