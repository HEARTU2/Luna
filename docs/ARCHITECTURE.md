# Architecture

Luna is a Swift 6 package with a SwiftUI app, a core library and a metadata CLI. There are no
third-party Swift dependencies. The installer invokes two pinned, checksum-verified tools
as separate processes. Both ship inside the app (`Contents/Resources/Helpers`); at launch `Helpers.prepare`
checks the private copy against its pin and, if it isn't there or doesn't match, writes a new private copy
from the checked bundled bytes. The build fetches and pins them with `luna-inspect fetch-helpers`.

| Area | Sources and responsibilities |
| --- | --- |
| Catalog | `Catalog.swift`. Bounded network responses, restricted endpoints, conservative listing and version interpretation. |
| Luna's own updates | `LunaRelease.swift`, `ReleaseToken.swift`, `ReleaseNotes.swift`, `ReleaseMonitor.swift`, `LunaUpdater.swift`. Release lookup with a token and an anonymous fallback, token validation and Keychain storage, release-note rendering, the policy for when to check, alert, skip and notify, and the signed in-place update. |
| Monitor and setup | `LunaModel.swift`, `PreparationModel.swift`, `LunaNotifications.swift`, `UpdateViews.swift`. Coordinate inventory, UI sheets, local preferences and checks. |
| Guided setup and enrollment | `SetupReadiness.swift`, `SetupGuideViews.swift`, `EnrollmentExport.swift`, `EnrollmentLog.swift`, `EnrollmentFailureView.swift`. Check what the Mac needs, run the one administrator step, classify its failures and write the redacted report. |
| Account sign-in | `AccountSignIn.swift`, `AccountSignInView.swift`, `PreparationModel.swift`. Runs `ipatool auth login` on a private pseudo-terminal (echo off, close-on-exec), answers its password and 2FA prompts, classifies every ipatool error into a failure with guidance, and stops ipatool on cancel or timeout. The password never appears in argv, the environment or logs. The sheet confirms the saved session with `auth info` afterwards. |
| Files and identity | `IPAArchive.swift`, `IPAPreflight.swift`, `MachOInspection.swift`, `InstallationPackage.swift`. Validate an authorized package in its private working copy. |
| Installation | `AppleAcquisition.swift`, `Helpers.swift`, `UnfairPlay.swift`, `ApplicationInstall.swift`, `InstallationFlow.swift`. Acquire, prepare, stage, verify, place and independently confirm. |
| Making apps open | `CatalystLibraryRepair.swift`, `MacCompatibility.swift`, `LaunchCheck.swift`. Add the Catalyst Swift search path, weak-link system libraries this Mac lacks, repair earlier installs on a copy, compare the app's minimum iOS with macOS, and explain a crash right after launch. |
| Downloads and progress | `FileDownload.swift`, `ByteProgress.swift`, `ProgressViews.swift`. Bounded downloads that report received and expected bytes, and the shared progress bar. |
| Inventory and management | `InstalledApps.swift`, `Updates.swift`, `InventoryExport.swift`. Scan known Applications roots, recheck bundle identity, restrict updates and export allowlisted metadata. |
| Receipts and preferences | `OperationReceipt.swift`, `LocalStore.swift` and `AccountModel.swift`. Store private state. Read interrupted records and recovery artifacts without moving them. |

## Transaction model

The installer uses a shared install flow for store acquisitions and user-selected files.
Archive and executable validation happen before placement. Updates require a newer matching package
and one revalidated, unprotected target. Luna verifies the staged destination copy and repeats the
eligibility check next to the replacement. A prior bundle is retained for inspection and Luna
confirms identity and executable bytes before marking success. A confirmed bundle and a successful
app process launch are distinct. If placement fails, Luna moves the previous bundle back and records
whether the same directory returned. Nothing rolls back automatically after placement succeeds.
Receipt-write failures, process death at six points and a full disk are covered by fixtures; power
loss isn't. Quarantine attributes are left in place and running apps are never forced closed.

Operation Manager uses the same per-operation journal from setup or import through placement.
Terminal states before placement are recorded separately from an interrupted or unconfirmed
placement. The app locks its state directory before creating its model. Receipt writes flush a
private sibling file before publishing it by rename. Startup reconciliation is read-only and
review acknowledgements live separately. Installed history is distinct from these receipts.

Batch review selects only confirmed mobile listing types with a recent comparable newer version, a
unique local copy, a usable location and no current protection or running process. Execution is serial,
exactly matches the reviewed version and requires an existing license. An unresolved record with a
known app identity excludes that app and any conflicting path. Unmatched evidence stops the batch. Checks can run while Luna is open. Updates and self-release discovery
require user action to install anything.

## Making converted apps open

dyld stops a converted app when a library it needs isn't where it looks. After conversion,
`CatalystLibraryRepair` reads every Mach-O in the bundle and compares its libraries with this Mac's
shared cache and disk. It adds `/System/iOSSupport/usr/lib/swift` as an `LC_RPATH` within existing
header padding, and marks a missing system library and its imports weak, in chained fixups or bind
opcodes. It never changes code or data, and refuses a file it can't read to the end. Changed nested code is
signed again inside out, then the whole app is verified.

At launch Luna checks the apps it converted. A repair is made on a clone, the original moves to
`Repair Backups`, and every other app change waits for the swap. Protected and running apps are skipped.

`LaunchCheck` looks for a new crash report of the process Luna just opened. It names a cause only when
the report shows it. The iCloud message also needs the line macOS logs for that process when CloudKit
refuses an app without the entitlement. Everything else gets the general explanation.

## Luna's own updates

`ReleaseMonitor` runs on the main actor and holds the policy; `ReleaseRepository` does the network work
through an injectable transport, so tests and the interface preview never reach GitHub. A check
loads the token from the Keychain once per launch, off the main thread, asks GitHub with it and, if
GitHub refuses, asks again without it. The result becomes a pending release that the main window
shows when no sheet, alert, or operation is active. Automatic checks run at launch and daily while
Luna is open. Manual checks run on request and can show a skipped release. The monitor stores the
skipped version in preferences. Switching off automatic checks leaves manual checks available.

The alert renders the release body up to the `<!-- install -->` marker and offers **Install and
Relaunch**, the release page, deferring or skipping the version. `LunaUpdater` runs only on that click.
It downloads the disk image and its `.sig`, verifies the Ed25519 signature over the tag and the image's
SHA-256 against the built-in public key, mounts the image read-only, and checks the app's identity,
version and code signature. It stages the new copy beside the current one, moves the current one to
`Previous Versions` and puts it back if the swap fails. Public releases are available through the same anonymous request used
when a saved token is absent or refused.

## Trust boundaries

Treat catalogs, remote notes, artwork, packages, local bundle metadata and helper output as untrusted.
Verify helper archive and executable digests against their pins, again before each run. Only
`EnrollmentExport` runs with administrator rights: a root-owned, digest-checked copy of UnfairPlay in a
root-only folder, started by a click, with the snapshot returned on standard output. Keep raw helper output, credentials, licenses and enrollment material out of
diagnostics and export. Use no-follow inventory paths and revalidate identity before mutations.
Storage uses descriptor-relative traversal of regular files on the bundle volume. It measures
allocated blocks, with no claim about reclaimable APFS space or associated data ownership.

The native window keeps the header and search in a persistent view. The library and discovery
are lists. The synthetic fixture uses an isolated bundle identity, local app roots, sample
catalog responses and private temporary support folders. It does not invoke account or install
helpers.
