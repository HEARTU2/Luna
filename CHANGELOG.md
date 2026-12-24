# Changelog

## 1.2.1 (16) · more dependable downloads and sign-in

- **Downloads are more dependable.** Luna now includes `ipatool` 2.8.3, and tries again by itself
  after a brief network or Apple service failure.
- A wrong verification code can be typed again without starting sign-in over.
- After an update, macOS asks once whether the new `ipatool` may use the Keychain. Luna waits for the
  answer and explains the window, instead of reporting a connection problem.
- Clearer messages for new App Store terms and paid apps. Luna asks once before it adds a free app to
  your account.

## 1.2.0 (15) · apps that open on more Macs, guided setup, progress bars

This release is about two things friends hit on new Macs: setup that stopped at "couldn't read this
Mac's App Store enrollment", and installed apps that macOS refused to open with "cannot be opened
because of a problem". Both now explain themselves, and most launch failures are fixed outright.

### Installed apps open on more Macs
- **Fixed: apps that closed at launch with "cannot be opened because of a problem".** Some apps and
  their bundled frameworks load Swift libraries, such as CoreNFC's, that a Mac has only as Mac
  Catalyst copies in `/System/iOSSupport/usr/lib/swift`. The converted app never searched that
  folder, so macOS stopped it at launch ("Library not loaded"). Tesla was one: its passport-reading
  framework needs `libswiftCoreNFC`. Luna now adds the folder to the app's library search path and
  signs the app again. This affected every macOS version, not only macOS 27.
- **Apps that link an iPhone-only or newer framework now open.** When an app or one of its
  frameworks links a system framework this Mac doesn't have, Luna links it weakly: the app opens and
  only the feature that uses it is unavailable. This works for apps built with current and older
  Xcode versions (chained fixups and bind opcodes). Apple Invites, for example, links `GeoToolbox`,
  which only exists on macOS 26 and later.
- **Apps installed by earlier versions are repaired automatically.** Each time Luna opens, it checks
  the apps it converted. One that would stop at launch is repaired on a copy beside it, signed and
  verified; only then does the copy take its place. The original is kept in
  `~/Library/Application Support/Luna/Repair Backups`, the repair appears in History as
  **Repaired to open on this Mac**, and a running app or protected app is never touched. If a repair
  fails, the app is left exactly as it was.
- **New installs are ready for future macOS versions.** They always get the Swift search path, even
  when nothing needs it yet, so a macOS update that moves more libraries there doesn't break them.

### Luna explains what it can't fix
- **Apps that close right after opening.** After opening a new install, Luna watches for a crash
  report and explains it on the install sheet: a missing library or framework, a missing piece of
  macOS, a refused signature, an app that needs iCloud, or an app that stopped itself for another
  reason. **Details** shows the report's own reasons and the top of the crashing thread, with **Show
  Crash Report** and **Copy Details**.
  ![An app that closed after opening](docs/screenshots/launch-problem.png)
- **Apps that need iCloud.** Some apps, such as Apple Invites, use iCloud as soon as they open. macOS
  allows that only with a permission Apple gives the app's developer, which a converted app can't have.
  Luna says so, and that installing again won't help, but only when the crash is in Apple's CloudKit
  and macOS logged the missing permission as the reason.
  ![An app that closed because it needs iCloud](docs/screenshots/needs-icloud.png)
- **Apps that need a newer macOS.** Luna compares the app's minimum iOS version with this Mac's macOS
  before downloading, and again before installing an update or an IPA file. Instead of installing an
  app that can't open, it says which macOS the app needs and where to update.
  ![An app that needs a newer macOS](docs/screenshots/needs-newer-macos.png)

### Setup that guides you through every step
- **Fixed: "UnfairPlay couldn't read this Mac's App Store enrollment".** macOS writes its App Store
  enrollment record only after an **iPhone or iPad app** from the Mac App Store has been installed
  and opened; a regular Mac app doesn't count. Luna used to advise opening "an app" and show one
  generic error. UnfairPlay's own message now reaches Luna, and this case says exactly what to do.
- **"Check this Mac".** The first-run check lists Apple silicon, macOS 14 or later, an administrator
  account, at least 2 GB of free space and an App Store iPhone or iPad app, each marked ready, to do or
  blocked, with what to do next.
  ![Check this Mac](docs/screenshots/onboarding.png)
- **A step-by-step enrollment guide.** Without an App Store iPhone or iPad app, the setup step shows
  four numbered steps with **Open App Store**, **Get Currency Converter** (a free, roughly 10 MB
  iPhone app that runs on Macs) and **Check Again**. Luna checks again by itself whenever you come
  back to it.
  ![The enrollment guide](docs/screenshots/onboarding-setup.png)
- **Specific enrollment errors.** Each failure has a headline, a plain explanation, numbered steps,
  the helper's own words under **Details**, and buttons for the likely fix. Covered cases: a Mac never
  enrolled, an enrollment record macOS left in an unexpected state, a Mac whose hardware identity
  can't be read, a cancelled or timed-out administrator prompt, and helper failures.
  ![An enrollment failure with steps](docs/screenshots/enrollment-failure.png)
- **Export Log….** Saves a short report (Luna, macOS, Mac model and helper versions, the account
  state and the error) to share with whoever helps you. The latest one is also kept in
  `~/Library/Logs/Luna/Enrollment.log`. It holds no password, Apple Account or enrollment data, and
  your home folder appears as `~`.
- The setup and Settings screens scroll to the help card when one appears.

### Progress you can read
- **Progress bars with percentages.** Installing or updating an app, updating Luna, downloading a
  helper and Update All show a progress bar and percentage instead of a spinner. Downloads show
  "12 MB of 340 MB", and every step shows how long it has been running, so a stalled step is easy to
  spot. App updates look up the store's listed size so their downloads can show a percentage too.
  Short work that can't be measured (search, sign-in, checks) keeps the spinner.
  ![Download progress](docs/screenshots/install-progress.png)

### Reliability
- **Sign-in, downloads and helper runs can no longer freeze.** Foundation's `waitUntilExit()` could
  wait forever after a helper had already exited, leaving Luna stuck on a step. Luna now stops
  reading at the end of the helper's output and waits a bounded time for its exit status.
- **An install that stops early no longer blocks the app.** When copying, checking or a last-moment
  refusal stopped an install before anything in Applications moved, or when the previous copy was put
  back, Luna still asked for a recovery review and refused to touch that app again. It now records that
  nothing changed and shows the specific reason, including a newer macOS requirement found in a
  downloaded update or an IPA file.
- **Download progress moves.** The bars for Luna updates and helper downloads stayed still because
  macOS never reported progress to them. Cancelling one of these downloads is no longer shown as a
  connection failure.
- **Closing the lid doesn't fail an install.** Time asleep no longer counts toward a step's time limit,
  and Luna keeps the Mac from going to sleep by itself while it installs.
- **Launch repairs are careful.** Only a problem that stops the app itself counts; an extension that
  can't load, or a library the app already treats as optional, doesn't make Luna replace the app. A
  repaired app keeps its install date and App Store version, so update checks still compare it
  correctly. Nothing else can change apps while a repair replaces one, the app
  is checked again right before the swap, and bundles around a changed library, such as an extension,
  are signed again too. A malformed program in a package is refused instead of crashing Luna, and a
  universal program that needs no repair installs unchanged.
- **Search accepts names with punctuation**, such as "Call of Duty: Mobile" and "24/7", and App Store
  links without `https://`.
- **App Store handoff:** **Try Again** appears when Luna doesn't see the app yet, and finding it later
  shows that it's installed.
- An IPA file opened while Luna is starting waits until Luna is ready instead of being dropped.
- Cancelling a setup check no longer leaves "Cancelling…" or "Checking…" on screen. The protection
  switch works on a Mac without an enrollment. A crash report from a helper with a similar name is no
  longer taken for the app's.

### Changed
- **Luna runs only its own tools.** ipatool and UnfairPlay come inside Luna and, if a copy fails its
  check, are downloaded by Luna from their pinned releases. Luna no longer looks for copies installed
  with Homebrew or in `/usr/local/bin` or `~/.local/bin`. **Choose…** in **Settings › Installation**
  still accepts a copy you pick, if it matches the same SHA-256.
- If Luna can't close right after installing its own update, it says the new version opens once you quit.

### Documentation
- The README covers every feature, which kinds of apps work, shortcuts, common questions and where
  Luna keeps things.
- The install, update, privacy, security, architecture, testing and release guides now describe the
  one administrator step, signed in-app updates, app repairs and crash explanations.
- New screenshots of the current app, including **Settings › Installation** and **App Updates**.

### For developers
- `scripts/prepare-ui-fixture.sh` gains `--enrollment-failure`, `--launch-problem`,
  `--needs-icloud` and `--needs-newer-macos`, and `--progress` plays a simulated install.
- Tests build small Mac Catalyst apps with clang to reproduce each launch failure, repair them and
  launch them again. There are now 197 tests, all offline and account-free by default.

## 1.1.2 (14) · Settings buttons that stay usable

### Fixed
- **Settings buttons no longer stay greyed out.** Opening Settings starts a quick setup check. When it
  finished, the window wasn't told, so **Choose…**, **Create Enrollment…** and the account buttons
  stayed disabled. On a Mac without an enrollment that left no way to create one.

### Added
- **Luna updates itself.** The update alert's **Install and Relaunch** downloads the new disk image,
  checks its Ed25519 signature against Luna's built-in release key, checks the app inside, keeps the
  current copy under `~/Library/Application Support/Luna/Previous Versions` and reopens Luna. A
  failure leaves the current copy in place. **View on GitHub** still opens the release page.
- **App updates are checked when Luna opens.** A new **Check when Luna opens** switch under
  **Settings › App Updates** (on by default) checks installed apps once per launch, alongside the
  daily or weekly schedule. Luna's own update check already runs at launch and can be turned off
  under **Settings › Software Update**.

## 1.1.1 (13) · sharper installer, smoother enrollment setup

### Changed
- **The installer window is sharp on Retina displays.** The disk image background is now a vector PDF
  instead of a 1x bitmap, so the "drag Luna to Applications" window no longer looks soft. (Finder
  draws a 2x bitmap or HiDPI TIFF background at double size, so those don't work.)
- **Setup waits for the enrollment.** On the setup step, **Continue** turns on once the tools, the
  Apple Account and the enrollment are all ready. **Set Up Later** still skips ahead.

### Fixed
- The enrollment's description no longer gets cut off at the bottom of the setup step.
- While the enrollment is being created, its row says to enter the administrator password when macOS
  asks. A new enrollment reads "Ready" instead of "0 private models".

## 1.1.0 (12) · create the enrollment on a new Mac

### Added
- **Create Enrollment…** in setup and **Settings › Installation** makes this Mac's preparation
  enrollment with one administrator password, so a Mac that never had one can install apps. Only the
  button starts it. Root copies UnfairPlay into a private root-only folder, checks the pinned SHA-256
  of that copy, runs it there and hands the snapshot back; Luna saves it 0600 in its private folder.
  Root never runs or writes a file in your folders. An unusable snapshot is kept beside the new one.
  See the [security review](docs/SECURITY_REVIEW.md#luna-110-enrollment-creation-redesigned).

### Fixed
- **Continue stayed greyed out after signing in.** On a Mac without an enrollment, setup could never
  finish; it now continues once the tools are ready and the account is connected. An account check
  that started before sign-in could also finish after it and report signed out; only the newest
  check now counts.
- **Install and Update are greyed out** on a Mac without an enrollment, with a tip saying where to
  create one, instead of starting and stopping at "Setup Required".
- Luna checks the enrollment at launch, not only when setup is open.

## 1.0.0 (11) · sign in inside Luna

### Added
- **Sign in inside Luna.** **Sign In…** in setup and **Settings › Apple Account** opens a sheet for the
  Apple Account email or phone number, the password and the 6-digit verification code. Terminal is
  no longer used. The sheet shows each step with the time it has taken (the first sign-in on a Mac
  prepares Apple authentication and can take a few minutes), and **Cancel** stops ipatool at any
  point. The password goes only to ipatool on a private terminal and is never saved, logged or
  placed in arguments or the environment.
- **Failures say what happened and what to do.** A wrong password (with Apple's own wording), a
  refused code, no network, an Apple outage, too many attempts, a locked account, an Apple page that
  needs a visit (only `apple.com` links open), a sign-in macOS wouldn't keep in the Keychain, and a
  timeout each get their own title, numbered steps and help link. **Copy Details** copies a report
  with email addresses, phone numbers and tokens removed.
- **Help getting a code.** When no pop-up arrives, illustrated steps show how to get a code in
  Settings on an iPhone, iPad or Mac. The help opens by itself after 45 seconds or when Apple asks
  again, and **Send a New Code** starts over with a fresh code.
- **An honest note about wrong passwords.** Apple asks for a code before it checks the email and
  password and doesn't say which part was wrong, so Luna can't warn about a wrong password. The
  sheet says so and links to iCloud.com to check the password there.
- **An email and phone format check** before anything is sent to Apple. It can be overridden with
  **I'm Sure, Continue**. A Caps Lock warning appears beside the password.
- `luna-inspect updates [storefront]` prints a read-only update comparison for troubleshooting.
- The third-party licenses, upstream notices and source information are in the app bundle.

### Changed
- **Update checks compare like with like.** Some apps number themselves differently from the App
  Store (Waymo calls itself 2.0.0 while the store lists 157). Luna now records the App Store's own
  version of each download and compares that. For apps it installed earlier, it compares the
  listing's release date with the day it downloaded the app, learning from the install history which
  copies came from the App Store.
- The update summary names the apps it couldn't compare and why, instead of a bare count such as
  "1 of 4 couldn't be compared".
- Batch updates check the App Store's version of each download, so apps with their own numbering
  update in a batch too.
- ipatool runs with the ordinary user and language settings a Terminal launch would have, and still
  nothing private.
- The project attribution, installation, privacy, troubleshooting and contributor documentation
  describe the new sign-in.

### Fixed
- Signing in no longer happens blind in Terminal, where the email, password and code prompts were
  hidden and a failure only said "Sign-in failed".
- A failed or abandoned sign-in no longer disables **Connect**, **Check Account** and **Continue** for
  up to 10 minutes.

### Known limits
- A wrong email or password shows up only after a code is entered, because Apple asks for the code
  first. Luna then says the sign-in wasn't accepted and suggests checking the details.
- Luna can't create a preparation enrollment, so a Mac without one can't install apps.
- Not signed with a Developer ID and not notarized: macOS asks you to approve Luna once.
- The sheet was tested end to end on a Mac Apple already trusts. A first sign-in on a new Mac,
  where Apple must send a code, has been shown to work with ipatool directly but not yet through
  the sheet.

## 0.5.1 (9) · tools included

### Added
- **The two preparation tools are included.** `ipatool` 2.8.1 and UnfairPlay 0.4.0 ship inside the app
  with their top-level MIT licenses. The build checks the pinned SHA-256 values, and Luna checks the
  binaries before use. Luna sets them up the first time it opens, with no download. Setup still offers **Download** if
  an included copy can't be used.

### Changed
- Builds with Xcode 16.4 and Swift 6.1, so hosted CI passes: the notification status and the
  open-after-install step no longer trip the stricter compiler.
- Setup, the install guide, the notices and the distribution notes describe the included tools. Handing
  the disk image to someone else now gives them both programs; see [Distribution](docs/DISTRIBUTION.md).
- The installer is about 31 MB instead of 2 MB.

## 0.5.0 (8)

### Added
- **Update alerts.** Luna checks this repository for a newer release when it opens and once a day
  while it stays open, and shows the changelog with **Download Update…**, **Remind Me Later** and
  **Don't Tell Me About This Version Again**. It never installs anything itself.
- **Release access.** Luna can use a read-only GitHub token stored in Keychain. It checks
  anonymously when a token is absent or refused and reports authorization errors in the app.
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

### Known limits
- Luna can't create a preparation enrollment, so a Mac without one can't install apps.
- Not signed with a Developer ID and not notarized: macOS asks you to approve Luna once.
- Recorded responses and sample data cover the token path. A live in-app check remains unverified.

## 0.4.0 (6) · security and reliability

- Removed the administrator enrollment step, which ran a user-writable helper as root. New or
  replacement enrollment is unavailable.
- Helpers are verified again before each run. Installed apps keep quarantine attributes. Running apps
  are asked to quit and never forced.
- Failed placements record whether the previous copy returned. Interrupted preparation no longer
  requires inspection. Operation Manager shows recovery paths.
- Fixed confirmation of `Contents` bundles, narrow-window layout, an oversized listing sheet and
  sheet accent color.

## 0.4.0 (5)

- Guided system and setup checks, deferred setup, native Settings categories and appearance.
- App information with technical disclosure, measured bundle storage and local compatibility notes.
- Reviewed serial updates, receipt-backed Operation Manager, measured download bytes and safe cancellation boundaries.
- CSV and JSON exports, configurable alerts and optional semantic-version release checks.
- Synthetic interface fixtures, accessibility labels and progress announcements.

## 0.3.0 (unreleased)

- Added a shared acquisition, IPA import, preparation, and installation flow.
- Added setup checks for pinned helpers and an Apple Account session.
- Added update eligibility, staged replacement, installed-copy confirmation, and failure recovery.
- Added an opt-in converted-app transaction test and isolated the UI fixture.

## 0.2.0 (unreleased)

### Added
- Listing artwork, price, category and a detail view.
- Package review before handoff, drag and drop, **Open IPA…** and opening IPA files with Luna.
- App details, sorting, filtering, context menus, history and updating from a newer authorized IPA.
- Daily or weekly update checks, a Dock badge and optional notifications.
- Settings window with general, update, account and privacy tabs, and menu commands.
- Original crescent icon and packaging scripts.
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
