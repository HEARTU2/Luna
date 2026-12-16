# Luna

[![Latest release](https://img.shields.io/github/v/release/HEARTU2/Luna?label=release&color=5b4bd6)](https://github.com/HEARTU2/Luna/releases/latest)
![macOS 14 or later, Apple silicon](https://img.shields.io/badge/macOS-14%2B%20%C2%B7%20Apple%20silicon-555)
[![License: GPL-3.0-or-later](https://img.shields.io/badge/license-GPL--3.0--or--later-555)](LICENSE)

Luna is a native Mac app that finds iPhone and iPad apps in the App Store and installs them on an
Apple silicon Mac, including apps their developers don't offer for Mac. Search, click **Install**, and
Luna downloads the app with your own Apple Account, prepares it, puts it in Applications, opens it and
tells you whether it stayed open.

**[Download the latest version](https://github.com/HEARTU2/Luna/releases/latest)** ·
[Install guide](docs/INSTALL.md) · [User guide](docs/USER_GUIDE.md) ·
[Troubleshooting](docs/TROUBLESHOOTING.md) · [Changelog](CHANGELOG.md)

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/home-dark.png">
  <img alt="Luna's main window with installed apps" src="docs/screenshots/home-light.png">
</picture>

*Screenshots in this repository use sample apps and sample data.*

## Contents

[What's new](#whats-new-in-120) · [Features](#features) · [Requirements](#requirements) ·
[Install](#install) · [First-time setup](#first-time-setup) ·
[Which apps work](#which-apps-work) · [Keyboard shortcuts](#keyboard-shortcuts) ·
[Updates](#updates) · [Privacy and security](#privacy-and-security) ·
[Where Luna keeps things](#where-luna-keeps-things) · [Questions](#questions) ·
[Documentation](#documentation) · [Build from source](#build-from-source) ·
[Status and limits](#status-and-limits) · [Legal](#legal)

## What's new in 1.2.0

- **Apps that wouldn't open now open.** Luna fixes the most common reason macOS says a converted app
  "cannot be opened because of a problem", and repairs apps it installed earlier.
- **Luna explains crashes** and refuses apps that need a newer macOS before downloading them.
- **Setup walks you through every step**, with a Mac check, a guide for Macs that were never enrolled
  with the App Store, and specific errors with steps.
- **Progress bars with percentages** for installs, updates and downloads.
- **More reliable:** no more frozen sign-ins, no more apps blocked after an install that stopped early,
  and installs survive a closed lid.

Every change is in the [changelog](CHANGELOG.md).

## Features

### Find apps

Search the App Store by name, or paste an App Store link. Pick the country whose store to search. A
listing shows the version, price, size, required iOS version, description, release notes and whether
the app is offered on a Mac. Apps with a real Mac version open in the App Store instead.

| Search | Listing |
| --- | --- |
| ![Search results](docs/screenshots/search.png) | ![An App Store listing](docs/screenshots/listing-details.png) |

### Install with one click

- Uses your Apple Account's license. Luna can request the license for a free app; a paid app must
  already be yours.
- Shows a progress bar, percentage, downloaded size and elapsed time for every step, with **Cancel**
  until the app is being placed.
- Checks the downloaded package, the converted app and the installed copy before calling it done.
- Keeps the Mac awake while it works, and carries on after the lid was closed.
- Installs an IPA file you're authorized to use: choose **File › Open IPA…**, or drop it on the window.

![Downloading an app, with progress](docs/screenshots/install-progress.png)

### Open apps that otherwise wouldn't

iPhone apps often expect libraries that a Mac keeps somewhere else, or frameworks it doesn't have. Luna
adds the missing search path and makes missing frameworks optional, so the app opens and only the
feature that needs them is unavailable. Each time Luna opens, it repairs apps it installed earlier the
same way, on a copy, and keeps the original.

### Say why when an app can't run

If an app closes right after opening, Luna reads the crash report and explains it: something missing
from macOS, a refused signature, an app that needs iCloud, or an app that stopped itself. An app that
needs a newer macOS is caught before it downloads.

| Needs iCloud | Needs a newer macOS |
| --- | --- |
| ![An app that closed because it needs iCloud](docs/screenshots/needs-icloud.png) | ![An app that needs a newer macOS](docs/screenshots/needs-newer-macos.png) |

### Keep apps up to date

- Checks installed apps when Luna opens, and daily or weekly if you like, with a Dock badge.
- Updates one app, or reviews several and updates them one after another.
- Asks a running app to quit and stops if it doesn't; it never forces one closed.
- Keeps the previous copy of an app it replaces.

| Review updates | Choose when to check |
| --- | --- |
| ![Reviewing updates](docs/screenshots/batch-review.png) | ![App Updates settings](docs/screenshots/settings-app-updates.png) |

### Manage your library

- Sort by name, recently added or storage, and see each app's version and size.
- **Protect** an app so Luna never replaces or removes it.
- Keep compatibility notes, reveal an app in Finder, or move it to the Trash.
- Export the list as CSV or JSON.
- See every install, update and repair in **Operation Manager** and **Installation History**.

| App details | Operation Manager |
| --- | --- |
| ![An installed app](docs/screenshots/installed-details.png) | ![Operation Manager](docs/screenshots/operation-manager.png) |

### Sign in without leaving Luna

The sign-in sheet handles the password and the verification code, shows with pictures how to get a
code from Settings when none pops up, and explains each failure. Your password goes only to the
included `ipatool` and is never saved.

| Verification code | When Apple refuses |
| --- | --- |
| ![The verification code step](docs/screenshots/signin-code.png) | ![A refused sign-in with steps](docs/screenshots/signin-failed.png) |

## Requirements

- A Mac with **Apple silicon** (M1 or later) running **macOS 14 Sonoma or later**. Some apps need a
  newer macOS than that.
- An **Apple Account** for App Store downloads.
- An **administrator password**, once, to create this Mac's enrollment.
- About 60 MB for Luna, and at least 2 GB free for setup and downloads.

## Install

The disk image contains an ad-hoc signed, unnotarized build. macOS can require per-app approval
before its first launch. Keep macOS protections enabled.

1. Download `Luna-<version>.dmg` and its `.sha256` file from the
   [Releases](https://github.com/HEARTU2/Luna/releases) page.
2. Check the download: `shasum -a 256 -c Luna-<version>.dmg.sha256` in the folder that holds both.
3. Open the disk image and drag **Luna** onto **Applications**.
4. Open Luna. When macOS says it could not verify it, choose **Done**, then open
   **System Settings › Privacy & Security** and choose **Open Anyway**.

![The installer window](docs/screenshots/installer.png)

The window above also shows these steps, and the disk image holds a `How to Open Luna` file. The full
guide, including macOS 14, is in [Install Luna](docs/INSTALL.md).

## First-time setup

Luna opens a short walkthrough the first time. You can leave it and return through **Help › Luna
Setup…**.

1. **Check this Mac.** Luna lists what it needs and marks what's missing.
2. **Tools.** `ipatool` and UnfairPlay come inside Luna and set themselves up.
3. **Apple Account.** Choose **Sign In…**. The first sign-in on a Mac can take a few minutes.
4. **Enrollment.** Choose **Create Enrollment…** and enter an administrator password once. macOS must
   first have opened an iPhone or iPad app from the Mac App Store; if it hasn't, Luna links a small free
   one and shows the steps.

| Check this Mac | The enrollment guide |
| --- | --- |
| ![Check this Mac](docs/screenshots/onboarding.png) | ![The enrollment guide](docs/screenshots/onboarding-setup.png) |

If a step fails, Luna says why, what to try and offers **Export Log…**. You can search and manage apps
without an enrollment; only Install and Update need it. See
[Create the enrollment](docs/INSTALL.md#create-the-enrollment).

## Which apps work

Whether an app runs is up to the app. In general:

| Kind of app | What to expect |
| --- | --- |
| Uses ordinary iPhone features | Usually opens and works. |
| Uses a framework the Mac doesn't have, such as NFC | Opens; that feature isn't available. |
| Needs a newer iOS than this Mac's macOS | Luna refuses it and names the macOS it needs. |
| Uses iCloud as soon as it opens, such as Apple Invites | Can't run. It needs a permission Apple gives only to the app's developer, and Luna says so. |
| Sends push notifications, shares data between apps, or signs in with Apple | Those parts may not work. |
| Checks that it came from the App Store or runs on an iPhone | May refuse to run. |

One app observed opening after Luna's repair is Tesla, on macOS 27.2.

## Keyboard shortcuts

| Keys | Action |
| --- | --- |
| ⌘K | Search |
| ⌘R | Refresh installed apps |
| ⌘U | Check for app updates |
| ⌘J | Operation Manager |
| ⌘Y | Installation History |
| ⌘O | Open an IPA file |
| ⌘, | Settings |
| Esc | Clear the search |

## Updates

Luna looks for a newer Luna when it opens and daily while it stays open. **Install and Relaunch**
downloads the update, checks its signature against Luna's release key, keeps your current copy and
reopens Luna. Nothing installs until you click. You can also be reminded later, skip a version, open the
release page, or turn automatic checks off.

![The update alert](docs/screenshots/update-alert.png)

**Settings › Software Update** can also include prereleases. Versions before 1.1.2 open the release page
instead; install 1.2.0 from the disk image there. See [Updating Luna](docs/UPDATING.md).

## Privacy and security

- **No telemetry, no Luna account.** Luna talks to Apple for the store and to GitHub for its own
  updates. See [Privacy](docs/PRIVACY.md) for every request.
- **macOS protections stay on.** Luna never turns off or asks you to turn off SIP, Gatekeeper,
  FileVault or Secure Boot, and never removes quarantine.
- **One administrator request.** Only **Create Enrollment…** asks, only when you click it. Root runs a
  private copy of UnfairPlay that was checked first.
- **Pinned tools.** Both included tools must match a SHA-256 built into Luna before every run.
- **Signed updates.** An update must carry a valid signature from Luna's release key.
- Crash reports are read on your Mac and go nowhere.

Luna has had a source review but no independent audit. See [Security](SECURITY.md) and the
[security review](docs/SECURITY_REVIEW.md).

## Where Luna keeps things

| Location | Contents |
| --- | --- |
| `~/Library/Application Support/Luna` | History, settings data and records of each operation |
| `…/Luna/Preparation` | The two tools, this Mac's enrollment and prepared models. Private: never share it |
| `…/Luna/Repair Backups` | Originals of apps Luna repaired |
| `…/Luna/Previous Versions` | The copy of Luna each in-app update replaced |
| `~/Library/Logs/Luna/Enrollment.log` | The latest enrollment report, with no password or account |

To remove Luna, see [Remove Luna](docs/INSTALL.md#remove-luna).

## Questions

**Why does macOS say it can't verify Luna or an app?** Luna and the apps it converts are signed on a
Mac without an Apple developer identity, so macOS asks you to approve each one once. Choose **Done**,
then **Open Anyway** in **System Settings › Privacy & Security**.

**Do I need a jailbreak or a paid developer account?** No.

**Can Luna get paid apps for free?** No. The app must already belong to your Apple Account.

**An app closed right away. Should I reinstall it?** Read what the install sheet says first. Luna fixes
the causes it can by itself; for the others, such as a missing iCloud permission, installing again
won't help.

**Will an update keep my data in an app?** Usually, but a converted app can behave differently after
an update. Luna keeps the previous copy of the app, not its data.

**Where do I report a problem?** Open an [issue](https://github.com/HEARTU2/Luna/issues) with your
Luna and macOS versions and the text from **Copy Details**. Leave out account details.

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
- An app that opens isn't proof that everything in it works. Luna confirms the installed copy and
  watches the launch; it can't test the app's features.
- Luna runs on macOS 14 or later but has been checked by hand only on macOS 15 and 27.
- Power loss during a replacement, VoiceOver speech, notification delivery on every Mac and a
  multi-app batch against real accounts are not tested. See [Testing](docs/TESTING.md).

## Legal

Preparing an App Store package removes its copy protection on your own Mac. Rules about that differ
between countries and under Apple's terms. Use Luna only for apps your Apple Account is licensed to
use, keep converted apps to yourself, and don't share them or Luna's saved preparation files. Luna does
not buy paid apps. See [Distribution](docs/DISTRIBUTION.md) before sharing this project with anyone.

Luna is licensed under the GNU General Public License, version 3 or later. See [LICENSE](LICENSE),
[Notices](NOTICE.md), and the [third-party notices](THIRD_PARTY_NOTICES.md) for separate terms.
Luna is independent of Apple and GitHub.
