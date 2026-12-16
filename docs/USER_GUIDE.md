# Using Luna

## First launch

Luna checks for macOS 14 or later on Apple silicon. **Check this Mac** lists what Luna needs, each
marked ready or to do: an Apple silicon Mac, macOS 14 or later, an administrator account (for the
one-time enrollment), at least 2 GB of free space and an iPhone or iPad app from the Mac App Store.

![Check this Mac](screenshots/onboarding.png)

The setup screen checks the two pinned
preparation tools, whether an Apple Account session is available and whether this Mac has a saved
enrollment. The two tools are included in Luna and set up by themselves; the setup screen only offers
**Download** or **Choose…** if that fails. **Create Enrollment…** asks for an administrator password
once. Use **Set Up Later** to browse and manage your library first.
Return through **Help › Luna Setup…** or open **Settings › Apple Account** and **Settings › Installation**.

If this Mac has never had an iPhone or iPad app from the Mac App Store, macOS hasn't enrolled it
yet, and the enrollment can't be created. The setup step then shows a four-step guide: **Open App
Store**, sign in, **Get Currency Converter** (a free, roughly 10 MB iPhone app; any free app under
"iPhone & iPad Apps" works), open it once, and come back. Luna checks again by itself when you return,
or choose **Check Again**.

![The enrollment guide on a Mac with no App Store iPhone app](screenshots/onboarding-setup.png)

If creating the enrollment fails, Luna says why with numbered steps, the helper's own words under
**Details**, and **Export Log…**, which saves a short report with no password, account or enrollment
data. The latest report is also in `~/Library/Logs/Luna/Enrollment.log`.

![An enrollment failure with steps and Export Log…](screenshots/enrollment-failure.png)

Use only an account and packages you are authorized to use. **Sign In…** opens a sheet inside Luna:
enter your Apple Account email and password, then the 6-digit code Apple sends to your other
devices. Luna passes them straight to its included `ipatool` over a private terminal it owns, never
saves them and never writes them to a log. The first sign-in on a Mac can take a few minutes while
ipatool prepares its identity with Apple; after that, sign-ins are quick and Apple usually skips the
code on this Mac.

![Signing in with an Apple Account](screenshots/signin-form.png)

Before contacting Apple, Luna checks that what you typed looks like an email address or phone number.
If it doesn't, Luna asks whether it's correct. Choose **Go Back** to fix it or **I’m Sure, Continue**
if it is right.

Apple asks for the code before it checks the password, so the code step appears even when the email
or password is wrong. If no code pops up on any of your devices within a few seconds, choose **Check
Email and Password**. If you're sure they're right, choose **Didn’t get a code?** in the sheet. It shows, with pictures, how to get a
code yourself: on an iPhone or iPad, **Settings › your name › Sign-In & Security › Two-Factor
Authentication › Get Verification Code**; on a Mac, **System Settings › your name › Sign-In &
Security › Get Verification Code**. **Send a New Code** starts the sign-in again so Apple sends a fresh
one. Every failure (wrong password, rejected code, no connection, locked account and others) is
explained in the sheet with steps to fix it, and **Copy Details** copies a report without your email
or password.

![Entering the verification code, with help for getting one from Settings](screenshots/signin-code.png)

Because Apple doesn't say whether the password or the code was wrong, a refused sign-in reads
**Apple didn’t accept the sign-in**. Choose **Edit Details** to check the email and password, or
**Send a New Code** if a code did pop up. To be sure the password works, sign in at
[iCloud.com](https://www.icloud.com); the sheet links there.

![A sign-in Apple didn't accept, with steps to fix it](screenshots/signin-failed.png)

Creating the enrollment is Luna's only administrator request, and only **Create Enrollment…** starts
it. Root runs a private, digest-checked copy of UnfairPlay and writes nothing in your folders (see
[security review](SECURITY_REVIEW.md)). A Mac without an enrollment can browse and manage its
library. See [Create the enrollment](INSTALL.md#create-the-enrollment).

## Search and app details

Press Command-K to focus search. Names with punctuation, such as "24/7", work. Type an app name or paste an App Store link, then press Return.
Name search uses the country in **Settings › General**. A link supplies its own country. Escape
clears the search when the field has focus.

![Search results](screenshots/search.png)

Open a result to see its description, listed version, size estimate, platform availability and
release notes. A native Mac listing opens in the App Store. Offerings vary by storefront.
**Technical Details** contains identifiers and other metadata.

![A listing](screenshots/listing-details.png)

## Installed apps and compatibility

The library reads the standard system and user Applications folders. Use **Get Info** for the
version, allocated bundle size, protection status, a local compatibility note and technical details.
Bundle size includes allocated blocks in regular files. Luna skips symbolic links and reports
unavailable measurements when the scan cannot complete. Associated app-data size is unavailable when
Luna lacks reliable ownership information.

![An installed app](screenshots/installed-details.png)

**Open** asks macOS to launch the selected copy. An observed process launch describes that session.
Runtime features such as sign-in, iCloud, push, hardware access and storage continuity require
separate tests. **Reveal in Finder** locates the app. **Protect from replacement and removal** blocks
Luna from updating or removing that identifier. **Move to Trash…** applies to the bundle and asks
for confirmation.

## Install or import

Choose **Install** to request the selected App Store package, prepare it and check the installed
result. A paid package requires an existing license. An explicitly requested individual
install can add a missing license for a confirmed free app. Choose **File > Open IPA…** or drop a
single IPA that you are authorized to install. The pipeline checks package identity and suitability
before writing to Applications. Read the native Gatekeeper first-launch confirmation if macOS
presents one.

Each step shows a progress bar with a percentage, the downloaded size and how long it has been
running, so a stalled step is easy to spot.

Luna keeps the Mac from going to sleep by itself while it installs. If you close the lid, the install
waits and continues after you open it. A download can sit still for a minute or two first.

![Downloading an app, with progress](screenshots/install-progress.png)

Before downloading, Luna compares the app's minimum iOS version with this Mac's macOS. An app that
needs a newer macOS is refused with the version it needs; Apple Invites, for example, needs macOS 26.

![An app that needs a newer macOS](screenshots/needs-newer-macos.png)

After converting an app, Luna checks every program inside it against this Mac. It adds the folder
where macOS keeps Swift libraries for iPhone and iPad apps to the app's search path, and links any
framework this Mac lacks weakly, so the app opens and only the feature that uses it is unavailable.
Then it signs the app again.

When Luna opens, it checks the apps it installed earlier the same way. One that would close at launch
is repaired on a copy, which replaces it only once it's signed and verified. The original is kept in
`~/Library/Application Support/Luna/Repair Backups` and History lists **Repaired to open on this
Mac**. Running and protected apps are left alone. Installing, updating and removing apps waits while a
repair replaces one.

If an app still closes right after Luna opens it, the install sheet explains the crash report: a
missing library or framework, a missing part of macOS, a refused signature, an app that needs
iCloud, or an app that stopped itself, which usually means it needs an iPhone-only service. Luna names
iCloud only when macOS logged it as the reason. **Details**, **Show Crash Report** and **Copy Details**
help whoever looks into it.

![An app that closed because macOS is missing something](screenshots/launch-problem.png)

![An app that closed because it needs iCloud](screenshots/needs-icloud.png)

![Operation Manager](screenshots/operation-manager.png)

Open **Apps › Operation Manager** with Command-J to see stages, measured bytes where available,
recent results and recovery guidance. Use **Cancel Operation** before placement begins. Once the
placement phase starts, let Luna finish checking the installed bundle. If an operation needs review,
leave retained copies in place and follow the troubleshooting guide. **Apps › Installation History**
with Command-Y shows the separate installation and removal history.

## Updates

**Check for App Updates** with Command-U compares installed marketing versions with the current
storefront where the versions can be ordered. The Dock badge counts unprotected, unique installed
copies with a newer listing. Luna also checks each time it opens; turn off **Check when Luna opens** under **Settings › App
Updates** to stop that. Catalog checks can also run daily or weekly while Luna is open.

![App Updates settings](screenshots/settings-app-updates.png)

![Reviewing a batch of updates](screenshots/batch-review.png)

**Update All…** opens a review of eligible apps. Review the installed and listed versions, change the
selection and choose **Update Selected**. Updates run serially. Luna skips running apps, protected
identifiers, ambiguous copies and apps that become ineligible. Batch updates require existing
licenses, use the reviewed version and keep previous bundles. A stop request cancels a cancellable
operation and skips pending entries. Read the completed, failed and skipped results in Operation
Manager.

For an individual update, close the target app first and save your work. Luna asks a running copy to
quit, waits ten seconds and stops the update if it stays open; it never forces an app closed. The
previous bundle is retained. A replacement can affect app data or authentication. Use **Update from
IPA…** for a newer authorized package when appropriate.

## Export and notifications

Choose **File > Export Installed Apps…** and select CSV or JSON. Compatibility notes are optional
and can contain text you entered, so review them before sharing. The export includes app names,
identifiers, versions, layout and protection status.

Under **Settings › App Updates**, turn on only the native alerts you want. macOS may ask for
permission. Luna requests it when you enable an alert. It sends generic operation summaries and
groups the result of a batch.

## Updating Luna itself

With automatic checks enabled, Luna checks GitHub when it opens and daily while it stays open.
**Install and Relaunch** downloads, verifies and installs the update, keeping your current copy, then
reopens Luna. You can also open the release page, be reminded later, or skip a version. **Settings › Software Update**
holds the update controls and optional token for a repository that requires access.
See [Updating Luna](UPDATING.md).

See [Troubleshooting](TROUBLESHOOTING.md) for error and recovery guidance.

A confirmed replacement may still have a retained previous copy. Operation Manager identifies
recorded copies and unresolved operations; confirmation does not prove a previous copy is safe to
delete. Keep recovery evidence until an independent usable recovery copy has been verified.
Mark Reviewed acknowledges inspection and does not remove a restriction or delete a copy.
