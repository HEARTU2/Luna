# Testing

## Automated checks

```sh
./scripts/test.sh                    # the offline suite
./scripts/check-private-material.sh  # secrets, home-folder paths and personal addresses in tracked files
./scripts/build-app.sh               # a release build must succeed and verify its signature
./scripts/package-release.sh         # the disk image must build, reopen and match the build
```

The suite generates its own packages, bundles, receipts, catalogs, release listings and helper
stand-ins in temporary folders. It needs no account, no administrator approval, no network and no
Keychain. It covers parsing, helper pinning, account and download errors, stalls and cancellation,
work folders, storage and export, inventory, catalog and version ordering, protection, placement
vetoes, receipt inspection, and Luna's own update check: token validation and redaction, the token
then anonymous fallback, one-time notices, skipping a version, release-note rendering, and a refused
Keychain.

Opt-in cases are skipped unless enabled:

| Variable | Case |
| --- | --- |
| `LUNA_FIXTURE_ACCEPTANCE=1` | Launches a developer-built app, mounts a small temporary disk image and checks data through failure and restore. Needs a logged-in session. |
| `LUNA_LIVE_APP` (optional `LUNA_LIVE_BUNDLE_ID`) | Installs, replaces and confirms an authorized converted app in a disposable folder. |
| `LUNA_BUNDLED_HELPERS=<Luna.app/Contents/Resources/Helpers>` | Sets up the real included tools in a temporary folder and runs each with `--version`. |

| `LUNA_LIVE_UPDATE_APP=<copy of Luna.app>` (optional `LUNA_LIVE_UPDATE_TAG`) | Downloads, verifies and installs a published Luna release over a copy in a temporary folder. Needs the network. |
| `LUNA_LIVE_ENROLLMENT=1` | Runs the real administrator export into a temporary folder. Asks for an administrator password. |

Luna 1.2.0 has 197 tests with Swift 6.2 or later, and 196 with the older Swift on GitHub's runner.
GitHub Actions runs the offline suite, a build and a fixture check on arm64 macOS 15 for each pull
request and release tag; see the [workflow runs](https://github.com/HEARTU2/Luna/actions).

## The interface preview

`./scripts/prepare-ui-fixture.sh` builds a sample-data copy of the app with its own identity, a
temporary inventory and support folder, and the flags listed in [Development](../DEVELOPMENT.md).
Helper, notification and install actions are disabled. Sign-in is simulated without contacting Apple:
an email containing "offline" fails as a network error, a password containing "wrong" is refused, the
code 000000 is rejected and any other code succeeds. It can show the first-run setup on a
Mac with no enrollment, an interrupted replacement, crash explanations, install progress and the update
alert, but it can't prove that an
install, a notification or a real update check works.

## Failure and continuity coverage

The suite injects a write failure at each receipt stage and at final confirmation, fails placement and
restore, kills a child process at six points (Swift 6.2 or later), restores by hand and compares bytes.

## Checked by hand

| Area | Observed |
| --- | --- |
| Update alert | In the preview: appears at launch, shows the notes, **Don't Tell Me About This Version Again** closes it and it stays quiet, the menu command shows it again, **Remind Me Later** closes it, **Alert Me Again** in Settings clears the skip. |
| In-app update | On December 16, 2026 Luna's updater code took a 1.1.2 beta copy to the published 1.1.2: offered, downloaded, verified, installed, old copy kept, updated app opened. The alert's own buttons weren't clicked in that run. |
| Second Mac, macOS 27.2 | A tester ran a 1.2.0 beta in December 2026: search, Settings, installing, cancelling and trying again worked, and an install finished after the lid was closed for two minutes. An app that failed at launch before Luna's repair opened. Apple Invites closed in CloudKit, which the iCloud message now explains. Luna itself didn't crash. |
| iCloud message | On macOS 15.8.3 a small test app without the iCloud entitlement reproduced the crash and got the iCloud message. Two other crashes, CloudKit misuse and an app's own trap, got the general one. Not yet seen on macOS 27. |
| Installer | The disk image opens with the arrow, steps and help file in light and dark system appearance on macOS 15.8. The packaged executable matches the build and the signature verifies. |
| Setup without an enrollment | The preview shows **Create Enrollment…**; **Continue** waits for it and **Set Up Later** skips. `LunaFixtureWelcomeStep`, `LunaFixtureAccount` and `LunaFixtureEnrollment` in the preview's Info.plist open the setup step signed in and with the enrollment missing, being created or ready; each state was captured on December 9, 2026. |
| Launch repairs | Offline tests build small Mac Catalyst apps with clang: one whose framework loads `@rpath/libswiftCoreNFC.dylib`, one linking a framework this Mac lacks (in both the chained-fixup and older bind-opcode formats), one with a full header. Each fails at launch, is repaired, launches and keeps a valid signature and its entitlements; in-place repair keeps the original and a failed repair leaves the app untouched. On macOS 15 on December 12, 2026, a real Apple Invites conversion got past its three missing frameworks after repair and then stopped on a macOS 26 Foundation symbol, as the version check now predicts. |
| Result screens | The preview's `--launch-problem`, `--needs-newer-macos`, `--enrollment-failure` and `--progress` screens were captured on December 12, 2026, and again with `--needs-icloud` on December 16. |
| Enrollment export | Offline tests run the administrator script with a stand-in helper: a pin mismatch never runs it, the work folder is removed, AppleScript quoting survives `osascript`. `LUNA_LIVE_ENROLLMENT=1` runs the real administrator export into a temporary folder; verified on macOS 15 on December 8, 2026. |

## Not established

| Area | Gap |
| --- | --- |
| macOS 14 | Luna builds for macOS 14, but no run there has been recorded. |
| Clean host | A recorded first launch from the downloaded disk image on a clean Mac, with each Gatekeeper dialog. |
| New-host installation | Create Enrollment followed by an install on a Mac that never had an enrollment. |
| Runtime | Sign-in, entitlements, push, iCloud, storage and data continuity of converted apps, which vary by app. |
| Acquisition | Account changes, expired sessions, unowned paid apps, storefront mismatches and the App Store handoff against real accounts. |
| Interface | VoiceOver speech, notification delivery on every Mac, the full resize and appearance matrix. |
| Power loss | A power cut during a replacement. |

Before a wider release, run the clean-host check on another Apple silicon Mac using the downloaded
files: verify the checksum, open the image, read the help file, drag to Applications, confirm macOS
blocks the first launch, approve it with **Open Anyway** exactly as written, launch, search, open a
listing, and check light, dark and the minimum window size. Record the macOS version, every dialog
and any difference. Stop on a malware or damaged warning.
