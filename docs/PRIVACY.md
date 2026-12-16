# Privacy

Luna has no telemetry, crash reporting, advertising, or Luna account. It reads some crash reports on
your Mac, described below, and sends them nowhere. The destinations below
describe requests Luna makes directly and requests made on its behalf by a helper.

## Network requests

| Destination | Use |
| --- | --- |
| Apple catalog and product pages | Search terms or listing identifiers and storefront. A version check sends installed identifiers to match current versions. |
| Apple image hosts | Artwork for catalog results. Luna restricts requests to trusted HTTPS hosts. |
| Apple through ipatool | Apple Account sign-in, license requests you initiate, and authorized downloads. The sign-in sheet hands the email (as an argument) and the password and code (typed on a private pseudo-terminal with echo off) to ipatool only. Luna doesn't save or log them; ipatool keeps its session in your Keychain. |
| GitHub helper release endpoints | Only if an included tool can't be set up: a download of the pinned, digest-verified release. Normally nothing is downloaded. |
| `api.github.com` release listing | Luna's own update check: the repository name, and your read-only token if you saved one. No other identifier is sent. Luna asks again without the token if GitHub refuses it. |
| `github.com` (your browser) | **Create Token on GitHub…** opens a prefilled form with the configured repository owner and permission. **View on GitHub** opens the release page. The browser handles any GitHub sign-in. |
| `github.com` release downloads | Only when you click **Install and Relaunch**: the release's disk image and its `.sig` file, following redirects only to GitHub's release-asset hosts. Nothing identifying is sent. |

Luna uses temporary web sessions for catalog, image and release requests: no cookies, no stored
credentials, no redirects for release listing requests. The App Store and your browser handle what
they open in their own processes. The update check runs each time Luna opens and once a day while it
stays open; turn it off in **Settings › Software Update**. The app update check also runs when Luna
opens; turn that off with **Check when Luna opens** in **Settings › App Updates**.

## Local data

Luna keeps preferences in the `app.luna.local` preferences domain. Under
`~/Library/Application Support/Luna` it keeps its app registry, last catalog report, installation
history, compatibility notes and operation receipts. Receipts can include app identifiers,
versions and local recovery paths. Support data is intended for the current local user. The private
preparation folder also holds verified dependencies and sensitive enrollment material. Temporary
working copies use a private folder and are removed after work or through stale-folder cleanup.
Recovery copies remain beside the destination for inspection. Keep enrollment, preparation models,
and recovery artifacts private. Review screenshots for account identifiers, local paths, and app
names before sharing them.

Luna keeps the originals of apps it repaired in `Repair Backups` and the copies of itself that in-app
updates replaced in `Previous Versions`, both in that folder. The latest enrollment report is in
`~/Library/Logs/Luna/Enrollment.log`. It lists the Luna, macOS, Mac model and tool versions, whether an
account is signed in, and the error, with no password, Apple Account or enrollment data.

**Crash reports.** When an app Luna just opened closes right away, Luna reads that app's report from
`~/Library/Logs/DiagnosticReports` and shows the reason in the install sheet. If the app stopped inside
Apple's CloudKit, Luna also reads that one process's CloudKit lines from the last five minutes of the
macOS log. Nothing is sent or stored. **Copy Details** puts the text on your clipboard only when you click
it, with your home folder shown as `~`.

The **update token**, if you save one, is kept in your login Keychain as `Luna update token` and is
not written to Luna's own files. The skipped release version and a few update-check preferences are
kept in Luna's preferences.

Compatibility notes can contain text you entered. CSV and JSON exports use an explicit metadata
allowlist and include those notes only when selected. Review your notes before sharing. Luna leaves
associated app data untouched.

**Settings › Apple Account** shows session status. The acquisition helper handles credentials and its
stored session. **Settings › Privacy & Security** clears installation history when requested.
Receipt history remains available for recovery. macOS notifications use short, generic summaries and
are configurable in **Settings › App Updates**.
