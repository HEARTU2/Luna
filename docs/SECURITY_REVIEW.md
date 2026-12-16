# Security and reliability review, Luna 0.4.0 (6)

This historical review covers build 6 and the fixes listed below. It used source inspection and
local tests on macOS 15.8.3. The review did not exercise administrator operations, live accounts,
or protected-content processing. An independent audit remains open.

Luna 0.5.0 added a per-state-directory lock, matched registry records to the bundle identifier,
and started flushing receipts before publication. Power loss itself remains untested.
Its update check sends the optional read-only token only to `api.github.com`. See
[Privacy](PRIVACY.md).

## Fixed

| # | Severity | Finding | Fix and evidence |
| --- | --- | --- | --- |
| F1 | **High** | Enrollment setup ran a helper as root from a folder the signed-in user can write. The digest was checked only when the helper was located, not before the root run, and the prompt could stay open for 15 minutes. Any process of that user could substitute the file and gain root once the owner approved. The output path was also user-writable. The step started automatically from an install when enrollment was missing. | Removed in build 6, then redesigned in 1.1.0 (below). |
| F2 | Medium | UnfairPlay ran after its digest had been checked only at location time. | Verified again before every run. A fixture script with the wrong digest is refused without executing. |
| F3 | Medium | Luna removed `com.apple.quarantine` from each app it installed, bypassing Gatekeeper's decision. | Removed. Tested with a quarantined fixture bundle. **Not tested with a real converted app.** |
| F4 | Medium | A running app was force-terminated after three seconds, risking unsaved data. New installs also terminated running copies. | One ordinary quit request, then the update stops. Only replacements ask. Verified with a real developer-built app that refused and later accepted. |
| F5 | Medium | Earlier packaged executables recorded local build paths. | Luna strips debug entries from its executable and the packager checks for home-directory paths. Review each helper and archive separately. |
| F6 | Medium | After a failed placement the receipt still claimed a retained backup, and a failed restore was silent. | Restore is checked by file identity and recorded; a failed restore keeps the backup and says so. |
| F7 | Low | Earlier ZIP packages contained Finder metadata that could interfere with signature verification after extraction. | Current releases use DMG packaging. Verify the app from the final image. |
| F9 | Low | An interrupted download was flagged for inspection forever and blocked batch updates, though no app folder had changed. | Operations without a recorded destination are shown as interrupted. An unreadable record during placement still requires inspection. |
| F10 | Low | Recovery paths were stored but never shown. | Operation Manager shows destination and previous copy. |
| F11 | Low | Post-install confirmation could never succeed for a bundle with a `Contents` folder. Converted apps seen on this Mac use the flat layout. | Reads the plist from `Contents`. Confirmed with a test. |
| F12 | Low | An unused public function restored "orphaned" backups into the real Applications folders. Retained backups would let it resurrect removed apps. | Removed; the folder-scoped helper is internal and unused by the app. |

## Consequence of F1

From build 6 to 1.0.0, a new Mac could not create an enrollment.

### Luna 1.1.2: in-app updates

**Install and Relaunch** replaces Luna with a newer release. Trust comes from an Ed25519 key, not
from GitHub: each release carries `Luna-<version>.dmg.sig`, a signature over
`luna-update-v1\n<tag>\n<sha256 of the image>` made with a private key kept outside the repository
on the release Mac. The public key is compiled into Luna.

- Asset URLs are built from the configured repository and tag. Downloads follow redirects only to
  `github.com`, `objects.githubusercontent.com` and `release-assets.githubusercontent.com`, with a
  size limit.
- The image is mounted read-only. The app inside must have Luna's bundle ID, the release's version
  and a valid code signature.
- The new copy is staged beside the current one. The current copy moves to
  `~/Library/Application Support/Luna/Previous Versions`, and is put back if the swap fails.
- No administrator rights are requested; a Luna the person can't replace shows an error and the
  release page.
- Verified end to end from a 1.0.0 test build to 1.1.1 on another Mac, and by the
  `LUNA_LIVE_UPDATE_APP` test.

Still open: losing the signing key means future releases can't be offered in place until a build
with a new key is installed by hand.

### Luna 1.1.0: enrollment creation redesigned

`EnrollmentExport` brings creation back with a design in which root never executes or writes a path
the signed-in person controls:

| F1 problem | 1.1.0 design |
| --- | --- |
| Root ran the helper from a user-writable folder. | Root copies the helper into a new `mktemp -d` folder under `/private/var/tmp` (root-owned, 0700) and runs only that copy. |
| Digest checked only at location time. | Root hashes the copy it is about to run and exits with status 86 on any mismatch, before running it. Luna also checks before asking, to avoid a pointless prompt. |
| User-writable output path. | UnfairPlay writes only inside the root folder with `HOME` and `TMPDIR` pointed there and a cleared environment. Root prints the snapshot as Base64 between markers; Luna, as the person, saves it with `O_EXCL` and moves it into place with `RENAME_EXCL`. |
| Started automatically from an install. | Only the **Create Enrollment…** button starts it. Install stays disabled until an enrollment exists. |
| Prompt could stay open 15 minutes. | Five-minute limit. |

The script text is compiled into Luna and passed to `osascript` as an argument; no script file is read.
`onlyEnrollmentExportRequestsAdministratorPrivileges` keeps the one request in `EnrollmentExport.swift`.
Offline tests run the script with a stand-in helper, including a pin mismatch that must not execute.
The real administrator export was run once into a temporary folder on macOS 15 (December 8, 2026).

**Still open:** an independent review of this design, and an end-to-end Create Enrollment plus install
on a Mac that never had an enrollment.

**Builds older than the fix still contain F1.** Exclude the old 0.2.0 and 0.3.0 ZIPs and affected
recovery builds from distribution.

## Remaining

| # | Severity | Remaining risk | Release impact |
| --- | --- | --- | --- |
| R1 | **Blocker** | Luna prepares FairPlay-protected apps with a third-party helper. | Review applicable anti-circumvention law and Apple terms before wider source or binary distribution. See [Distribution](DISTRIBUTION.md). |
| R2 | Medium | Pinned third-party helpers run unsandboxed with the user's full rights. The pin proves identity, not safety. As of 0.5.1 both ship inside the app. | Independent helper audit remains open. |
| R3 | Medium | No automatic rollback when confirmation fails after placement. Restore is manual. | Document the recovery procedure. |
| R4 | Medium | Retained backups accumulate as hidden bundles, and a reviewed receipt can't be dismissed, so unresolved evidence can block batch updates. | Review and resolve evidence before retrying. |
| R5 | Low | A same-user process can still swap a helper between verification and launch, including during sign-in, where a swapped helper would receive the account password Luna types to it. Luna verifies the pinned digest immediately before each launch. Since 1.2.0 Luna runs only its own copies in its private folder, or one chosen in Settings; it no longer searches Homebrew, `/usr/local` or `~/.local/bin`. | Independent review remains open. |
| R6 | Low | Build 6 wrote receipts atomically without a forced flush. | 0.5.0 flushes before publication. Power loss is untested. |
| R7 | Low | Build 6 matched install registry entries by path alone. | 0.5.0 also verifies the bundle identifier. |
| R8 | Low | Build 6 allowed concurrent Luna processes for one state folder. | 0.5.0 takes a per-state-directory lock. |
| R9 | Low | Receipts and Operation Manager show local paths, which can include the account name. Review before sharing a screenshot. | Documented. |
| R10 | Low | Artwork was size-checked after the response was read. Only allowlisted Apple image hosts are used. | Review the resource limits for runtime artwork. |
| R11 | Unknown | macOS may register a hidden backup bundle with Launch Services. | Not tested. |
| R12 | Info | An earlier artwork candidate had unrecorded origin. | 0.5.x uses the scripted Luna icon. Exclude unverified artwork from the release. |

## Areas reviewed without a confirmed finding

Archive and Mach-O bounds, path and link rejection (existing tests); temporary folders (0700 folders,
private files, exclusive creation); descriptor-relative inventory and storage scans; catalog, artwork
and release requests (ephemeral, bounded, restricted redirects); account handling (only session
status is read, helper output isn't stored, no logging calls in the app); export allowlist and CSV
formula escaping; fixture isolation (fingerprints of production data, preferences and installed apps
were unchanged by fixture sessions). See [Testing](TESTING.md) for current coverage and gaps.

### Luna 1.2.0: changing converted apps so they open

Luna now edits the Mach-O load commands of apps it converted, then signs them again ad hoc. This is
the same trust level UnfairPlay's conversion already gives them; no Apple or developer signature is
removed that wasn't already replaced.

- Only three changes are made, and never to code or data: an `LC_RPATH` for
  `/System/iOSSupport/usr/lib/swift` added to the main executable inside existing zero padding
  before the first section (refused if the padding isn't zero), `LC_LOAD_DYLIB` turned into
  `LC_LOAD_WEAK_DYLIB` for a system library this Mac doesn't have, and the weak-import bit set on
  that library's imports in the chained-fixup table or bind opcodes. Sizes and offsets don't change.
- A library counts as missing only when it isn't in this Mac's shared cache or on disk, including
  under `/System/iOSSupport`. The app's own frameworks are never weakened when present.
- Malformed headers, unknown fixup formats and bind streams that can't be read to the end are left
  untouched, and load commands shorter than their fields are refused. Changed nested libraries and every
  bundle around them are signed inside out with entitlements and flags preserved,
  then the app is verified with `codesign --verify --deep --strict`.
- At launch, repairs run only on apps in Luna's flat converted layout that aren't protected or
  running. The repair is made on a copy; the original moves to
  `~/Library/Application Support/Luna/Repair Backups` (0700) only after the copy is signed and
  verified, and it's put back if the swap fails.
- Weak-linking turns a guaranteed failure at launch into a possible crash later if the app calls the
  missing feature. Luna's launch check reads only the user's own crash reports, redacts the home
  folder, and shows them locally; nothing is sent anywhere. If an app stopped inside CloudKit, Luna also
  reads that one process's CloudKit lines from the last five minutes of the macOS log.
- Two Macs have run these repairs: macOS 15.8.3 and macOS 27.2. On the second, an app that had failed
  at launch opened after its repair, with no later crash report.
- Downloads for Luna and its tools changed how they report progress. The size limits, the allowed hosts
  and the checks after a download are the same.
