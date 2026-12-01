# Changelog

## 0.5.1 (9) · tools included

### Added
- **The two preparation tools are included.** `ipatool` 2.8.1 and UnfairPlay 0.4.0 ship inside the app
  with their MIT licenses, checked against pinned SHA-256 values when the app is built and again before
  use. Luna sets them up the first time it opens, with no download. Setup still offers **Download** if
  an included copy can't be used.

### Changed
- Builds with Xcode 16.4 and Swift 6.1, so hosted CI passes: the notification status and the
  open-after-install step no longer trip the stricter compiler.
- Setup, the install guide, the notices and the distribution notes describe the included tools. Handing
  the disk image to someone else now gives them both programs; see [Distribution](docs/DISTRIBUTION.md).
- The installer is about 31 MB instead of 2 MB.

## 0.5.0 (8) · first private release

### Added
- **Update alerts.** Luna checks this repository for a newer release when it opens and once a day
  while it stays open, and shows the changelog with **Download Update…**, **Remind Me Later** and
  **Don't Tell Me About This Version Again**. It never installs anything itself.
- **Private repository access.** A read-only GitHub token, kept in your Keychain, lets Luna see a
  private repository's releases. If there is no token, or GitHub refuses it, Luna checks the way a
  stranger would, which works for a public repository. A rejected token and an unreadable repository
  are each reported once.
- **Settings › Software Update**, with the automatic check, prereleases, a skipped-version reset and
  token entry. **Luna › Check for Luna Updates…** in the menu.
- **A disk image installer** whose window and help file explain approving an app that isn't
  notarized, plus a SHA-256 checksum, `scripts/package-release.sh`, and hosted CI for pull requests,
  tags and manual starts.
- Documentation rewritten for what Luna does today, with screenshots: install, updating, user guide,
  privacy, security, architecture, development and release process.

### Changed
- On a Mac with no saved enrollment, setup says plainly that installing apps is turned off there,
  shows that first, and offers **Continue Without Installing**.
- The Apps menu and library button read **Check for App Updates** so they aren't confused with Luna's
  own update check.
- The install sheet reads the installed-app list Luna already has instead of scanning Applications
  while the window draws.
- The private-material check also rejects GitHub tokens, home-folder paths and personal addresses.
- The published repository starts from a new history. The earlier local history stays with its author.

### Known limits
- Luna can't create a preparation enrollment, so a Mac without one can't install apps.
- Not signed with a Developer ID and not notarized: macOS asks you to approve Luna once.
- The token path against the private repository has been tested with recorded responses and sample
  data; its first live use is by the repository owner.

## 0.4.0 (6) · local development, security and reliability review

- Removed the administrator enrollment step, which ran a user-writable helper as root. New or
  replacement enrollment is unavailable.
- Helpers are verified again before each run. Installed apps keep quarantine attributes. Running apps
  are asked to quit and never forced.
- Failed placements record whether the previous copy returned. Interrupted preparation no longer
  requires inspection. Operation Manager shows recovery paths.
- Fixed confirmation of `Contents` bundles, narrow-window layout, an oversized listing sheet and
  sheet accent color.
- Catalog candidate: renamed, stripped of build paths, packaged without Finder metadata, with public
  documents, tests, checks and CI.

## 0.4.0 (5) · local development

- Guided system and setup checks, deferred setup, native Settings categories and appearance.
- App information with technical disclosure, measured bundle storage and local compatibility notes.
- Reviewed serial updates, receipt-backed Operation Manager, measured download bytes and safe cancellation boundaries.
- CSV and JSON exports, configurable alerts and optional semantic-version release checks.
- Synthetic interface fixtures, accessibility labels and progress announcements.

## 0.3.0 (unreleased)

### Added
- One-click install: search result, update, drag and drop, File > Open and the toolbar all download
  the package, prepare it with UnfairPlay, install it and open it.
- A missing license is resolved automatically for free apps and the download retried once. Paid apps
  are not bought; Luna points to the App Store instead.
- First-run preparation for both verified helpers, the Apple Account and one enrollment export.
- Automatic, checksum-verified download of pinned ipatool 2.8.1 and UnfairPlay 0.4.0.
- Encrypted App Store packages and publisher IPAs now install; the device-license stop is gone.
- `Settings > Preparation`, with account, helpers, enrollment, model cleanup and project link.
- Private install registry so converted Mac-layout apps remain visible and updatable.
- Direct **Update** action, running-copy quit, staged replacement and installed-byte confirmation.
- A live converted-app transaction test, enabled with `LUNA_LIVE_APP`.

### Changed
- Search buttons say **Install**; the route chooser and publisher-consent toggle are removed.
- Updates replace the installed bundle and relaunch it instead of handing an IPA to Apple.
- Ad-hoc output means macOS asks **Open Anyway** once per app; Luna clears quarantine.
- Native Mac listings fall back to the App Store and can be checked afterwards.
- The catalog tolerates a `v` prefix on marketing versions.
- History sources are named for what they are: App Store download or IPA file.
- Version 0.3.0 (4).

### Fixed
- A same-name native Mac app no longer blocks installing an iPhone app.
- Converted flat bundles are verified and confirmed correctly.
- The UI fixture is isolated in release and debug builds.

## 0.2.0 (unreleased)

### Added
- Listing artwork, price, category and a detail view.
- Package review before handoff, drag and drop, **Open IPA…** and opening IPA files with Luna.
- App details, sorting, filtering, context menus, history and updating from a newer authorized IPA.
- Daily or weekly update checks, a Dock badge and optional notifications.
- Settings window with general, update, account and privacy tabs, and menu commands.
- Original crescent icon, packaging and public export scripts.
- GPL-3.0-or-later license, included inside the app bundle.
- **Protect from changes** for any installed app.

### Changed
- Large executables are validated by streaming.
- Downloads fail on stalls instead of after a fixed 10 minutes, include part files in progress and check free space first.
- Clearer errors for storage, offline, limit and repeat cases.

### Fixed
- Quit works with a sheet open, asks before interrupting work and removes working copies.
- Old working copies are cleared at launch.
- A filter in use stays visible when the list becomes short.
- App identifiers containing "401" are no longer read as an expired session.

## 0.1.0

- Search, App Store handoff, installed app inventory, Apple download through `ipatool`, package validation and installer handoff.
