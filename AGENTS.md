# Notes for coding agents

Luna is a Swift package for a macOS app that installs App Store iPhone and iPad apps on Apple
silicon. Read [Architecture](docs/ARCHITECTURE.md) before changing behavior.

## Commands

```sh
./scripts/test.sh
./scripts/build-app.sh
./scripts/prepare-ui-fixture.sh
```

## Rules

- There is one install path: download the store package with ipatool, prepare it with UnfairPlay
  (decrypt, then ad-hoc sign a Mac app), install it into Applications and confirm the copy. Do not
  reintroduce a route chooser, a publisher-consent gate or a device-license refusal.
- The pinned helpers are third-party release binaries verified by SHA-256 (ipatool 2.8.3,
  UnfairPlay 0.4.0). Update the version, the digests (archive, binary and license) and the tests together. Both ship inside the app; the build fetches them and `Helpers.prepare` installs a private copy from them. UnfairPlay runs setup,
  decrypt and convert as the user. `EnrollmentExport`, started only by **Create Enrollment…**, is the one
  request for administrator access; a test keeps it the only one. Its design is in the
  [security review](docs/SECURITY_REVIEW.md). Don't add or widen a privileged path without a reviewed
  design and the owner's approval.
- Don't strip quarantine from installed apps or force-terminate a running app.
- Do not weaken or ask users to disable SIP, AMFI, Gatekeeper, FileVault or Secure Boot. Ad-hoc apps
  still show the normal Gatekeeper first-launch confirmation; say so rather than hiding it.
- No telemetry. No secrets, account data, enrollment snapshots, models or proprietary packages in
  code, tests, logs or screenshots. Helpers may download from their official GitHub releases.
- Never replace or remove an app the user has protected, or change which apps are protected on their
  behalf. The private install registry exists only so converted Mac-layout apps stay visible.
- Repair a converted app on a copy, keep the original, and touch only apps Luna converted. Name a cause
  for a crash only when the crash report or the macOS log proves it.
- The update signing key never enters the repository, CI or a log.
- Don't claim a behavior works unless it was observed. Keep status text accurate.
- Obtain maintainer approval before pushing, tagging, publishing, or signing in to an account for
  project work.
- Tests must not need an account, an administrator prompt, install apps or touch real app folders.
  A disabled live test may use real converted bytes through `LUNA_LIVE_APP`.

## Local deployment convention

Before implementation and again after the final build, check for active Luna transactions and do not
interrupt them. Gracefully quit Luna, preserve any existing `/Applications/Luna.app` outside
Applications, verify the new `.build/Luna.app`, install it into `/Applications`, verify its identity,
version, executable and local signature, then launch that copy and inspect its actual window and process.
Preserve preferences, data, account sessions and protected apps. Never disable Gatekeeper or strip
quarantine to make Luna launch. If deployment fails, preserve or restore the previous working copy.
