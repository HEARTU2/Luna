# Using Luna

## First launch

Luna checks for macOS 14 or later on Apple silicon. The setup screen checks the two pinned
preparation tools, whether an Apple Account session is available and whether this Mac has a saved
enrollment. The two tools are included in Luna and set up by themselves; the setup screen only offers
**Download** or **Choose…** if that fails. Use **Set Up Later** (or
**Continue Without Installing** on a Mac with no enrollment) to browse and manage your library first.
Return through **Help › Luna Setup…** or open **Settings › Apple Account** and **Settings › Installation**.

![First-run setup on a Mac with no saved enrollment](screenshots/onboarding-setup.png)

Use only an account and packages you are authorized to use. **Connect…** opens the helper’s sign-in
prompt in Terminal. Luna reads whether a session exists and reuses it where appropriate.

Luna never asks for administrator access. Creating or replacing the private enrollment is turned off
because it ran a helper as administrator from a user-writable folder (see
[security review](SECURITY_REVIEW.md)). Installation requires a saved enrollment. A Mac without one can browse and manage its library. See
[Install Luna](INSTALL.md#what-works-on-a-new-mac).

## Search and app details

Press Command-K to focus search. Type an app name or paste an App Store link, then press Return.
Name search uses the country in **Settings > General**. A link supplies its own country. Escape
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

![Operation Manager](screenshots/operation-manager.png)

Open **Apps › Operation Manager** with Command-J to see stages, measured bytes where available,
recent results and recovery guidance. Use **Cancel Operation** before placement begins. Once the
placement phase starts, let Luna finish checking the installed bundle. If an operation needs review,
leave retained copies in place and follow the troubleshooting guide. **Apps › Installation History**
with Command-Y shows the separate installation and removal history.

## Updates

**Check for App Updates** with Command-U compares installed marketing versions with the current
storefront where the versions can be ordered. The Dock badge counts unprotected, unique installed
copies with a newer listing. Catalog checks can run daily or weekly while Luna is open.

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
You can open the release page, be reminded later, or skip a version. **Settings › Software Update**
holds the update controls and optional token for a repository that requires access.
See [Updating Luna](UPDATING.md).

See [Troubleshooting](TROUBLESHOOTING.md) for error and recovery guidance.

A confirmed replacement may still have a retained previous copy. Operation Manager identifies
recorded copies and unresolved operations; confirmation does not prove a previous copy is safe to
delete. Keep recovery evidence until an independent usable recovery copy has been verified.
Mark Reviewed acknowledges inspection and does not remove a restriction or delete a copy.
