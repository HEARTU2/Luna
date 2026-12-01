# Releasing Luna

A release is a version tag, a disk image with its checksum, and release notes that Luna shows to
people who already have it.

## Before you start

- The branch is clean and passes `./scripts/test.sh` and `./scripts/check-private-material.sh`.
- No Luna operation is running on this Mac (**Operation Manager** is empty).
- You're signed in with `gh auth status`.

## Steps

1. **Version.** Set `CFBundleShortVersionString` (for example `0.5.1`) and raise `CFBundleVersion` in
   `Sources/LunaApp/Info.plist`. Luna compares tags and its own version by semantic versioning, so a
   version must go up.
2. **Changelog.** Add a section to [CHANGELOG.md](../CHANGELOG.md) and write
   `docs/releases/<version>.md`, which becomes the release notes. Put the changes first, then a line
   containing only `<!-- install -->`, then installation text. Luna's update alert shows only what
   comes before that line.
3. **Test and package.**

   ```sh
   ./scripts/test.sh
   ./scripts/package-release.sh
   ```

   The script builds (downloading and verifying the two included tools if they aren't cached), refuses an
   executable that records a home folder path, lays out the installer
   window, writes `dist/release/Luna-<version>.dmg` and its `.sha256`, then reopens the image to check it, including
   that the tools inside still match their pins.
   It needs a logged-in desktop; macOS may ask once to let your terminal control Finder. Use
   `--no-layout` on a machine without one.
4. **Check the image.** Open it. The window should show the arrow, the three steps and the help file.
   Copy Luna out, mark it as downloaded and confirm macOS asks for approval:

   ```sh
   xattr -w com.apple.quarantine "0081;00000000;Safari;" /path/to/copy/Luna.app
   spctl --assess --type execute -vv /path/to/copy/Luna.app   # expected: rejected
   ```

5. **Tag and publish.**

   ```sh
   git tag -a v0.5.1 -m "Luna 0.5.1"
   git push origin main v0.5.1
   gh release create v0.5.1 dist/release/Luna-0.5.1.dmg dist/release/Luna-0.5.1.dmg.sha256 \
     --title "Luna 0.5.1" --notes-file docs/releases/0.5.1.md
   ```

   Add the SHA-256 to the notes if you want it beside the text. Hosted CI runs for the tag.
6. **Verify.** Download the asset from the release page, run `shasum -a 256 -c`, open it and check the
   version in **Settings › About**. With the previous Luna and a read-only token, check that the alert
   appears.

## After a release

Deploy the new build on your own Mac by the convention in [AGENTS.md](../AGENTS.md). Keep the
`dist/release` files until the next release; they aren't committed.
