# Updating Luna

Luna looks for a newer version of itself on GitHub and tells you when it finds one. It installs an
update only when you click **Install and Relaunch**; it never updates by itself.

## What you see

With automatic checks enabled, Luna reads the configured repository's releases at launch and daily
while open. If a newer eligible release exists, a window shows its version, date, and changes.

![The update alert](screenshots/update-alert.png)

| Choice | What happens |
| --- | --- |
| **Install and Relaunch** | Downloads the disk image, checks it against Luna's release signing key, checks the app inside (bundle ID, version and code signature), keeps your current copy in `~/Library/Application Support/Luna/Previous Versions`, puts the new one in its place and reopens Luna. If anything fails, your current copy stays as it was. |
| **View on GitHub** | Opens the release page. Download the disk image there and follow [Install Luna](INSTALL.md). |
| **Remind Me Later** | Closes the window. Luna offers the same release again the next time it opens, and once a day while it stays open. |
| **Don't Tell Me About This Version Again** | Luna stays quiet about this version. A newer version alerts again. |

Closing the window with the Escape key counts as **Remind Me Later**.

Install and Relaunch needs permission to replace Luna where it is (an administrator account for
`/Applications`). If Luna can't, it says so and **View on GitHub** still works. Updates are only
offered in place from Luna 1.1.2; earlier versions open the release page. A prerelease of a version is
offered the finished release.

### How an update is verified

Each release has `Luna-<version>.dmg.sig`, an Ed25519 signature over the release tag and the disk
image's SHA-256. The public key is built into Luna, and the private key stays on the release Mac.
Luna downloads only from `github.com` and GitHub's release-asset hosts, rejects an image that is
larger than expected, mounts it read-only and installs only a correctly signed Luna with the
expected version.

The window waits for a quiet moment. It never appears over an installation, an update batch, the
first-run setup or another alert.

A release without release notes shows no **What's new** box. Release notes are shown as headings,
lists and emphasis; links in them aren't clickable.

## Settings

**Settings › Software Update** holds the controls.

![Software Update settings](screenshots/settings-software-update.png)

- **Check for Luna updates automatically** is on by default. Turn it off and Luna checks only when
  you choose **Luna › Check for Luna Updates…** or **Check Now**.
- **Include prereleases** also offers releases marked as prereleases.
- **Check Now** and **Luna › Check for Luna Updates…** always answer, even for a skipped version, and
  say when Luna is up to date.
- **Alert Me Again** appears when you've skipped a version.

## Reading a private repository

Luna can read public releases anonymously. For a private repository you can access, use a
repository-scoped GitHub token with **Contents: Read-only**. The token goes in Luna's Software
Update settings.

### Make the token

1. Open **Settings › Software Update**, scroll to **Private Repository Access** and choose
   **Create Token on GitHub…**. Your browser opens GitHub's token page with the name `Luna update
   check`, the owner, a 366 day expiry and **Contents: Read-only** already filled in.
2. Under **Repository access**, choose **Only select repositories** and pick the Luna repository.
   GitHub doesn't let a link choose this for you.
3. Choose **Generate token**. GitHub may ask for your password or a code first.
4. Copy the token, which starts with `github_pat_`, paste it into Luna's **Token** field and choose
   **Save Token**. Luna checks it right away.

![Private repository access](screenshots/settings-private-repository.png)

The token can read the repository's contents, including releases, and nothing else. It can't change
anything. Don't give it more access than that.

### Where it goes

- It's stored in your login **Keychain**, under the name `Luna update token`.
- Luna sends it only to `api.github.com`, only when it looks for releases, and never follows a
  redirect with it.
- Luna never writes it to a log, a report, an export or a screenshot.
- Remove it any time with **Remove Token**.

Luna is signed ad-hoc, so each new version has a different signature. After an update, macOS may ask
once whether the new Luna may use the saved token. Choose **Always Allow**. If you refuse, Luna keeps
working and checks without the token; Settings says what happened.

### If the token stops working

Luna asks with the token first. If GitHub refuses it, Luna asks again without it, as it would for a
public repository, and uses that answer. If both fail, Luna tells you once. A fine-grained token that
you made with the prefilled 366 days expires after a year; make a new one the same way.

| Message | Meaning |
| --- | --- |
| GitHub rejected the saved token | It has expired, been revoked, or was copied incompletely. Make a new one. |
| The saved token can't read Luna's releases | It exists but lacks read access to this repository's contents. Check the repository and permission on GitHub. |
| Luna can't see its releases | GitHub did not make the configured repository visible to Luna. If the repository requires access, check your token and its permissions. |
| This Mac appears to be offline | There is no connection. Nothing is wrong with the token. |
| The rate limit was reached | GitHub limits anonymous requests. Wait, or add a token, which has a higher limit. |

### Collaborator access

GitHub may restrict fine-grained tokens for collaborators on repositories owned by another personal
account. Check the token's repository access in GitHub. Luna accepts classic tokens and displays a
warning because those tokens can grant broader access. Use a narrowly scoped token when available.
Keep each token in the account that created it.

## For maintainers: what the alert shows

Luna reads the release's **notes** (the body text). It shows everything before the line
`<!-- install -->` and ignores the rest, so a release body can carry both a changelog and install
instructions. Put the changelog first. See [Releasing](RELEASING.md).

Luna compares the release's tag with its own version using semantic versioning. Tags look like
`v1.0.0`. Drafts are ignored. A tag Luna can't read is ignored.
