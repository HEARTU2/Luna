# Luna

Luna is a native Mac app for finding iPhone and iPad apps and installing them on an Apple silicon
Mac. Search the App Store, choose **Install**, and Luna downloads the app with your own Apple Account
license, prepares it to run on a Mac, puts it in Applications, opens it and checks the result.

![Luna's main window with installed apps](docs/screenshots/home-light.png)

*Screenshots in this repository use sample apps and sample data.*

## What Luna does

- **Search** the App Store by name or by pasting a link. Listings show the version, size, price,
  release notes and whether the app is offered on a Mac.
- **Install** an App Store app or an IPA file you already have. Luna downloads with the existing store
  license (through [ipatool](https://github.com/majd/ipatool)), prepares the package with
  [UnfairPlay](https://github.com/DrWhax/unfairplay), signs the result with an ad-hoc signature, installs
  it into Applications and confirms the installed copy. **Both tools are included in the app** and Luna
  sets them up the first time it opens, so there is nothing else to download.
- **Update** installed apps one at a time or in a reviewed batch. Luna keeps the previous copy and
  asks a running app to quit; it never forces one closed.
- **Manage** your library: version, size, a protection switch that stops Luna from replacing or
  removing an app, compatibility notes, and CSV or JSON export.
- **Recover** from trouble with Operation Manager, which records every step and every retained copy.
- **Stay current**: Luna checks GitHub for a newer Luna when it opens and shows what changed. You can
  skip a version you don't want. See [Updating Luna](docs/UPDATING.md).

Luna has no telemetry and no account of its own. See [Privacy](docs/PRIVACY.md).

## Requirements

- A Mac with **Apple silicon** running **macOS 14 Sonoma or later**.
- To install apps: an Apple Account that already has a license for the app, signed in through Luna's
  setup, and a preparation enrollment saved on that Mac. **Luna cannot create an enrollment**, so a Mac that doesn't already
  have one can search the App Store and manage the apps it has, but can't install new ones. See
  [What works on a new Mac](docs/INSTALL.md#what-works-on-a-new-mac).

## Install

Luna is not signed with an Apple Developer ID and is not notarized, so macOS asks you to approve it
the first time. This is expected, takes about a minute, and leaves every macOS protection switched on.

1. Download `Luna-<version>.dmg` and its `.sha256` file from the
   [Releases](https://github.com/HEARTU2/Luna/releases) page while signed in to GitHub.
2. Check the download: `shasum -a 256 -c Luna-<version>.dmg.sha256` in the folder that holds both.
3. Open the disk image and drag **Luna** onto **Applications**.
4. Open Luna. When macOS says it could not verify it, choose **Done**, then open
   **System Settings › Privacy & Security** and choose **Open Anyway**.

![The installer window](docs/screenshots/installer.png)

The window above also shows these steps, and the disk image holds a `How to Open Luna` file. The full
guide, including macOS 14, is in [Install Luna](docs/INSTALL.md).

## Updates

Each time Luna opens it checks this repository for a newer release. When there is one, it shows the
changelog and lets you download it, be reminded later, or skip that version.

![The update alert](docs/screenshots/update-alert.png)

Because this repository is private, Luna needs a read-only token to see its releases. **Settings › Software
Update** opens GitHub's token page already filled in. [Updating Luna](docs/UPDATING.md) walks through it.

## Documentation

| For | Read |
| --- | --- |
| Installing and first launch | [Install Luna](docs/INSTALL.md) |
| Updates, the token and skipping a version | [Updating Luna](docs/UPDATING.md) |
| Using Luna | [User guide](docs/USER_GUIDE.md) |
| Something went wrong | [Troubleshooting](docs/TROUBLESHOOTING.md) |
| What Luna sends and stores | [Privacy](docs/PRIVACY.md) |
| Reporting a vulnerability | [Security](SECURITY.md) |
| How it is built | [Architecture](docs/ARCHITECTURE.md), [Development](DEVELOPMENT.md), [Contributing](CONTRIBUTING.md), [Testing](docs/TESTING.md) |
| Making a release | [Releasing](docs/RELEASING.md) |
| What changed | [Changelog](CHANGELOG.md) |
| Third-party tools and licenses | [Notices](NOTICE.md) |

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

Luna 0.5.1 is a private release made by one developer. Be clear-eyed about what is and isn't
established:

- Conversion doesn't make an iPhone app a Mac app. Sign-in, push notifications, iCloud, app groups,
  hardware features and saved data can behave differently, or not work. Test an app before relying on it.
- Installed apps keep macOS's first-launch approval prompt. Luna never removes quarantine.
- Power loss during a replacement, VoiceOver speech, notification delivery on every Mac and a
  multi-app batch against real accounts are not tested. See [Testing](docs/TESTING.md).
- Luna has had a source review and a fix pass, not an independent audit. See the
  [security review](docs/SECURITY_REVIEW.md).

## Legal

Preparing an App Store package removes its copy protection on your own Mac. Rules about that differ
between countries and under Apple's terms. Use Luna only for apps your Apple Account is licensed to
use, keep converted apps to yourself, and don't share them or Luna's saved preparation files. Luna does
not buy paid apps. See [Distribution](docs/DISTRIBUTION.md) before sharing this project with anyone.

Copyright © 2026 Sam B. HEARTU2. Luna is free software under the GNU General Public License, version 3 or
later, with no warranty. See [LICENSE](LICENSE) and [NOTICE.md](NOTICE.md). Apple, App Store, iPhone,
iPad and Mac are trademarks of Apple Inc. Luna is an independent project and is not affiliated with or
endorsed by Apple.
