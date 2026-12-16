# Releasing Luna

A binary release includes a version tag, disk image and SHA-256 file, release notes, and the
corresponding Luna source with build scripts. Include the applicable helper sources and their
checksums. Preserve each component's license. A documentation-only update needs no disk image.

## Before packaging

- Verify [distribution requirements](DISTRIBUTION.md) and the
  [third-party inventory](../THIRD_PARTY_NOTICES.md) for the exact binaries. Resolve open
  redistribution and source-availability questions for the intended release.
- Confirm the reviewed tree is free of private material. Review Git history, tags, screenshots,
  CI logs, and older assets separately from the current tree.
- Check Operation Manager for active installs or replacements and let them finish.
  Keep a verified copy of the currently installed Luna available before any local deployment.

## Build and review

1. For a new binary release, update `CFBundleShortVersionString` and `CFBundleVersion` in
   `Sources/LunaApp/Info.plist`. Luna compares the semantic version to the release tag.
2. Add a [changelog](../CHANGELOG.md) entry and `docs/releases/<version>.md`. Place the changes
   before a line containing only `<!-- install -->`. Luna shows the text before that marker in
   its update alert.
3. Run the existing checks and build the image.

   ```sh
   ./scripts/check-private-material.sh
   ./scripts/test.sh
   ./scripts/package-release.sh
   ```

   Then sign the image for the in-app updater with `swift scripts/sign-update.swift v<version>
   dist/release/Luna-<version>.dmg` and upload `Luna-<version>.dmg.sig` with the release. The signing
   key stays in `~/.luna-release` on the release Mac.

   Copy the previous `docs/releases/<version>-sbom.json`, set the version and build, and replace the
   SHA-256 of the Luna executable and the disk image with those of the final files. Any change to
   Luna's code after this means building, signing and updating the manifest again.

   Use `--no-layout` if no Finder session is available for package creation. The script writes the
   DMG and checksum to `dist/release/`, reopens the image, and checks the app signature,
   executable, build number, and helper pins.
4. Inspect the final image and compare it to the build. Verify the DMG layout, help file, signature,
   bundle identifier, exact helper digests, and the approved license and notice material.
   Check metadata and embedded paths in the app and archive. Confirm that the selected source
   availability mechanism is accessible to recipients. The Luna source archive must match the
   exact release tree. Exclude Git metadata, machine-specific archive ownership, ignored evidence,
   and helper binary caches.
5. For first-launch acceptance, verify the download on a clean Apple silicon Mac and follow
   [Install Luna](INSTALL.md). Use the normal per-app authorization prompt when offered.
   Record the actual dialog and the macOS version. Keep Gatekeeper and all other protections
   enabled. Apply the [local deployment convention](../AGENTS.md#local-deployment-convention)
   for a replacement on a development Mac.

## Publish and verify

With release approval, tag the approved commit and create `Luna-<version>-source.tar.gz` from that tag
with `git archive`. Publish these files with the approved notes:

| File | Why |
| --- | --- |
| `Luna-<version>.dmg` and `.dmg.sha256` | The app, and its checksum for people who download it. |
| `Luna-<version>.dmg.sig` | Without it, **Install and Relaunch** refuses the update. |
| `Luna-<version>-source.tar.gz` and `.sha256` | Luna's corresponding source. |
| `Luna-<version>-helper-source.zip` and `.sha256` | The module sources the third-party notices cite. |

Download the uploaded
assets and compare their SHA-256 values with the local verified copies. Check the release version
and repository visibility. Record any in-app release check and clean-host results separately
from hosted CI. Keep release assets and corresponding source evidence available.

A repository visibility change is a separate decision from publishing a release to that
repository. Review the historical distribution surface before changing access.
