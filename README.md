# Luna

Luna is a native Mac app for finding iPhone and iPad apps and installing them on an Apple silicon
Mac. Search the App Store, see what is already installed, or prepare an authorized app for
installation once the Mac has a preparation enrollment, which Luna creates with one administrator prompt.

![Luna's main window with installed apps](docs/screenshots/home-light.png)

*Screenshots in this repository use sample apps and sample data.*

## What Luna does

- **Search** the App Store by name or by pasting a link. Listings show the version, size, price,
  release notes and whether the app is offered on a Mac.
- **Sign in** to your Apple Account inside Luna, with the verification code step, clear errors and
  help getting a code from Settings. Your password goes only to the included `ipatool` and is never
  saved.
- **Install** a licensed App Store app or an authorized IPA on a Mac with a saved enrollment. Luna
  uses [ipatool](https://github.com/majd/ipatool) for App Store acquisition and
  [UnfairPlay](https://github.com/DrWhax/unfairplay) to prepare the package. It places the ad-hoc
  signed app in Applications and verifies the installed copy. Luna includes both tools.
- **Open on more Macs.** After converting an app, Luna makes sure it can find the Swift libraries a
  Mac keeps for iPhone and iPad apps, and links frameworks this Mac doesn't have weakly, so the app
  opens and only the feature that needs them is missing. Apps installed earlier are repaired when
  Luna opens, with the original kept. If an app still closes right after opening, Luna reads the
  crash report and says why, and it refuses an app that needs a newer macOS before downloading it.
- **Guide setup.** First-run setup checks the Mac (Apple silicon, macOS, an administrator account,
  free space, an App Store iPhone or iPad app) and walks through each missing step. Every setup
  failure has a plain explanation, numbered steps and **Export Log…**.
- **Show progress.** Installs, updates and downloads show a progress bar, a percentage, the size and
  how long each step has taken.
- **Update** installed apps one at a time or in a reviewed batch. Luna keeps the previous copy and
  asks a running app to quit; it never forces one closed.
- **Manage** your library: version, size, a protection switch that stops Luna from replacing or
  removing an app, compatibility notes, and CSV or JSON export.
- **Review** recorded operations and retained prior bundles in Operation Manager.
- **Stay current**: Luna checks GitHub for a newer Luna when it opens and shows what changed. You can
  skip a version you don't want. See [Updating Luna](docs/UPDATING.md).

Luna has no telemetry and no account of its own. See [Privacy](docs/PRIVACY.md).

## Requirements

- A Mac with **Apple silicon** running **macOS 14 Sonoma or later**.
- Installation requires this Mac's preparation enrollment. Store downloads also
  require an Apple Account session. Individual installs can request a license for a confirmed free
  app. Paid apps and batch updates require an existing license.
- **Create Enrollment…** in setup or **Settings › Installation** makes one. It asks for an
  administrator password once. See [Create the enrollment](docs/INSTALL.md#create-the-enrollment).

## Install

The disk image contains an ad-hoc signed, unnotarized build. macOS can require per-app approval
before its first launch. Keep macOS protections enabled.

1. Download `Luna-<version>.dmg` and its `.sha256` file from the
   [Releases](https://github.com/HEARTU2/Luna/releases) page. Sign in if the release requires access.
2. Check the download: `shasum -a 256 -c Luna-<version>.dmg.sha256` in the folder that holds both.
3. Open the disk image and drag **Luna** onto **Applications**.
4. Open Luna. When macOS says it could not verify it, choose **Done**, then open
   **System Settings › Privacy & Security** and choose **Open Anyway**.

![The installer window](docs/screenshots/installer.png)

The window above also shows these steps, and the disk image holds a `How to Open Luna` file. The full
guide, including macOS 14, is in [Install Luna](docs/INSTALL.md).

## Updates

With automatic checks enabled, Luna looks for a newer release when it opens and daily while it
stays open. **Install and Relaunch** downloads the update, verifies its signature, keeps your current copy
and reopens Luna. You can also open the release page, defer, or skip a version.

![The update alert](docs/screenshots/update-alert.png)

Public releases are available to the anonymous check. For a private release repository, you can
save a repository-scoped, read-only token under **Settings › Software Update**.
See [Updating Luna](docs/UPDATING.md).

## Documentation

| For | Read |
| --- | --- |
| Installing and first launch | [Install Luna](docs/INSTALL.md) |
| Updates, the token and skipping a version | [Updating Luna](docs/UPDATING.md) |
| Using Luna | [User guide](docs/USER_GUIDE.md) |
| Something went wrong | [Troubleshooting](docs/TROUBLESHOOTING.md) |
| What Luna sends and stores | [Privacy](docs/PRIVACY.md) |
| Reporting a bug or vulnerability | [Issues](https://github.com/HEARTU2/Luna/issues) and [Security](SECURITY.md) |
| How it is built | [Architecture](docs/ARCHITECTURE.md), [Development](DEVELOPMENT.md), [Contributing](CONTRIBUTING.md), [Testing](docs/TESTING.md) |
| Making a release | [Releasing](docs/RELEASING.md) |
| What changed | [Changelog](CHANGELOG.md) |
| Project license and third-party licenses | [License](LICENSE), [Notices](NOTICE.md), [Third-party notices](THIRD_PARTY_NOTICES.md) |

## Build from source

You need Swift 6 and the Xcode command line tools on an Apple silicon Mac.

```sh
./scripts/test.sh              # offline tests, no account needed
./scripts/build-app.sh         # builds .build/Luna.app, ad-hoc signed, with the two tools included
./scripts/package-release.sh   # builds dist/release/Luna-<version>.dmg
```

The build downloads each included tool once from its official release and refuses any file that doesn't
match the SHA-256 pinned in the source. `LUNA_BUNDLE_HELPERS=0 ./scripts/build-app.sh` skips them for a
quick build; Luna then downloads them on first use.

## Status and limits

- Conversion doesn't make an iPhone app a Mac app. Sign-in, push notifications, iCloud, app groups,
  hardware features and saved data can behave differently, or not work. Test an app before relying on it.
- Some apps can't run on a Mac at all: they use iPhone-only services or need a newer macOS. Luna
  explains these instead of fixing them.
- Installed apps keep macOS's first-launch approval prompt. Luna never removes quarantine.
- Power loss during a replacement, VoiceOver speech, notification delivery on every Mac and a
  multi-app batch against real accounts are not tested. See [Testing](docs/TESTING.md).
- Installation confirmation and process launch are separate checks. Runtime compatibility and
  sign-in vary by app. Luna and its bundled tools are still awaiting an independent audit.
  See the [security review](docs/SECURITY_REVIEW.md).

## Legal

Preparing an App Store package removes its copy protection on your own Mac. Rules about that differ
between countries and under Apple's terms. Use Luna only for apps your Apple Account is licensed to
use, keep converted apps to yourself, and don't share them or Luna's saved preparation files. Luna does
not buy paid apps. See [Distribution](docs/DISTRIBUTION.md) before sharing this project with anyone.

Luna is licensed under the GNU General Public License, version 3 or later. See [LICENSE](LICENSE),
[Notices](NOTICE.md), and the [third-party notices](THIRD_PARTY_NOTICES.md) for separate terms.
Luna is independent of Apple and GitHub.
