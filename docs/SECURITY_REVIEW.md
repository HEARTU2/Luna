# Security and reliability review, Luna 0.4.0 (6)

November 30, 2026. Base commit `1132b51` plus the fixes described here. This was a source review
with local tests on one Mac (macOS 15.8.3) by an AI coding agent. It is not a third-party audit. No
administrator operation, account action, protected-content processing or change to an owner app was
performed.

> This is a historical build 6 report. Luna 0.5.0 addresses R8 (a lock allows one Luna per state
> folder) and R7 (a registry record needs the matching bundle identifier), and part of R6 (receipts
> flush before they are published; power loss itself is still untested). The other open items stand. The update check added in 0.5.0 sends an
> optional read-only token only to `api.github.com`; see [Privacy](PRIVACY.md).

## Fixed

| # | Severity | Finding | Fix and evidence |
| --- | --- | --- | --- |
| F1 | **High** | Enrollment setup ran a helper as root from a folder the signed-in user can write. The digest was checked only when the helper was located, not before the root run, and the prompt could stay open for 15 minutes. Any process of that user could substitute the file and gain root once the owner approved. The output path was also user-writable. The step started automatically from an install when enrollment was missing. | Removed. Luna has no path that requests administrator access. `noSourcePathRequestsAdministratorPrivileges` reads the sources; the built binary contains none of the prompt strings. |
| F2 | Medium | UnfairPlay ran after its digest had been checked only at location time. | Verified again before every run. A fixture script with the wrong digest is refused without executing. |
| F3 | Medium | Luna removed `com.apple.quarantine` from each app it installed, bypassing Gatekeeper's decision. | Removed. Tested with a quarantined fixture bundle. **Not tested with a real converted app.** |
| F4 | Medium | A running app was force-terminated after three seconds, risking unsaved data. New installs also terminated running copies. | One ordinary quit request, then the update stops. Only replacements ask. Verified with a real developer-built app that refused and later accepted. |
| F5 | Medium | The public candidate's binary recorded the build folder, including the account name and private project path. | Debug entries stripped; the verifier searches the extracted app. |
| F6 | Medium | After a failed placement the receipt still claimed a retained backup, and a failed restore was silent. | Restore is checked by file identity and recorded; a failed restore keeps the backup and says so. |
| F7 | Low | The candidate ZIP held Finder metadata files, so other extractors produced an invalid signature. | Omitted; the verifier extracts with `unzip`. |
| F8 | Low | The public build was named `Luna.app`, so dragging it to Applications could replace another app of that name. | Named **Luna Catalog Preview**. |
| F9 | Low | An interrupted download was flagged for inspection forever and blocked batch updates, though no app folder had changed. | Operations without a recorded destination are shown as interrupted. An unreadable record during placement still requires inspection. |
| F10 | Low | Recovery paths were stored but never shown. | Operation Manager shows destination and previous copy. |
| F11 | Low | Post-install confirmation could never succeed for a bundle with a `Contents` folder. Converted apps seen on this Mac use the flat layout. | Reads the plist from `Contents`; tested. |
| F12 | Low | An unused public function restored "orphaned" backups into the real Applications folders. Retained backups would let it resurrect removed apps. | Removed; the folder-scoped helper is internal and unused by the app. |

## Consequence of F1

A Mac that already has a saved enrollment or model keeps working. A new Mac cannot create one, and an
existing one cannot be replaced. Re-enabling this requires a design in which root never executes or
writes a user-controlled path, and an independent review. That work was not attempted.

**Older builds still contain F1.** This includes `dist/Luna-0.2.0-*` and `dist/Luna-0.3.0-*` (full
private builds), the copies under `.build/recovery*`, and history before this review. Don't run their
setup step and don't distribute them. Nothing was deleted.

## Remaining

| # | Severity | Remaining risk | Release impact |
| --- | --- | --- | --- |
| R1 | **Blocker** | The private build exists to decrypt FairPlay-protected apps with a third-party tool. Distributing it or its source raises anti-circumvention and Apple terms questions this review can't clear. | Keep private. Excluded from the candidate. |
| R2 | Medium | Pinned third-party helpers run unsandboxed with the user's full rights. The pin proves identity, not safety. Neither was audited. As of 0.5.0 both ship inside the app. | Private build only. |
| R3 | Medium | No automatic rollback when confirmation fails after placement. Restore is manual. | Private build only. |
| R4 | Medium | Retained backups accumulate as hidden bundles, and a reviewed receipt can't be dismissed, so batch updates stay blocked until its file is moved by hand. | Private build only. |
| R5 | Low | A same-user process can still swap a helper between verification and launch, including in the Terminal sign-in script, where it could capture the account password typed there. Helper search includes Homebrew and `/usr/local` folders. | Private build only. |
| R6 | Low | Receipts are written atomically without a forced flush. Power loss is untested. | Private build only. |
| R7 | Low | The install registry matches by path alone, so a different app later placed at a registered path would be listed as Luna's. | Private build only. |
| R8 | Low | Nothing prevents two running copies of Luna from working at once. | Private build only. |
| R9 | Low | Receipts and Operation Manager show local paths, which can include the account name. Review before sharing a screenshot. | Documented. |
| R10 | Low | Artwork is size-checked only after the whole response is read (Apple image hosts only). | Not in the candidate. |
| R11 | Unknown | macOS may register a hidden backup bundle with Launch Services. | Not tested. |
| R12 | Info | The earlier local history used a machine email address, and an image of unrecorded origin resembled Apple's App Store glyph. | Resolved for 0.5.0: the published repository starts from a new history and omits that image. |

## Areas reviewed without a confirmed finding

Archive and Mach-O bounds, path and link rejection (existing tests); temporary folders (0700 folders,
private files, exclusive creation); descriptor-relative inventory and storage scans; catalog, artwork
and release requests (ephemeral, bounded, restricted redirects); account handling (only session
status is read, helper output isn't stored, no logging calls in the app); export allowlist and CSV
formula escaping; fixture isolation (fingerprints of production data, preferences and installed apps
were unchanged by fixture sessions). A scan of all Git blobs found no private-key or token patterns,
no personal mail addresses and no package or enrollment files.
