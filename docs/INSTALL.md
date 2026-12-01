# Install Luna

## Requirements

- A Mac with Apple silicon (M1 or later).
- macOS 14 Sonoma or later. Luna checks this and tells you if the Mac doesn't qualify.
- About 60 MB for Luna, which includes its two tools. Apps you install need their own space; Luna warns when a download won't fit.

## Why macOS asks you to approve Luna

Apple only skips its first-launch check for apps signed with a paid Developer ID and notarized by
Apple. Luna is neither. It carries an ad-hoc signature, which proves the files haven't changed since
they were built but doesn't say who built them. So macOS stops Luna the first time and asks you to
approve it. It asks once for each copy of Luna you install.

You approve Luna with a normal macOS control. You never need to turn off Gatekeeper, System Integrity
Protection or any other protection, and Luna doesn't ask you to.

## Download from GitHub

This repository is private, so sign in to GitHub in your browser with an account that has access.

1. Open the repository's **Releases** page and choose the newest release.
2. Under **Assets**, download `Luna-<version>.dmg` and `Luna-<version>.dmg.sha256`.
3. Open Terminal, go to the folder that holds both files and run:

   ```sh
   shasum -a 256 -c Luna-0.5.1.dmg.sha256
   ```

   It prints `Luna-0.5.1.dmg: OK`. Use the version you downloaded. If it prints anything else, delete
   both files and download them again.

## Install

1. Open `Luna-<version>.dmg`. A window opens with Luna, the Applications folder and a help file.

   ![The installer window](screenshots/installer.png)

2. Drag **Luna** onto **Applications**. If Luna is already installed, quit it first and choose
   **Replace**.
3. Eject the disk image.

## Open Luna the first time

### macOS 15 Sequoia or later

1. Open **Luna** from the Applications folder. macOS says it could not verify Luna. Choose **Done**.
2. Open **System Settings**, choose **Privacy & Security** and scroll to the **Security** section.
3. Next to the message about Luna, choose **Open Anyway**.
4. Enter your password or use Touch ID. Choose **Open** if macOS asks again.

The **Open Anyway** button stays for about an hour after the blocked attempt. If it is missing, open
Luna again and return to Privacy & Security.

### macOS 14 Sonoma

Control-click Luna in Applications, choose **Open**, then choose **Open** in the dialog. The steps
for Sequoia also work.

### If macOS says something else

- **"Luna is damaged and can't be opened"** or a malware warning: don't override it. Move Luna to the
  Trash, download it again and compare the checksum as above. The checksum is the proof that the file
  is the one that was published.
- **No Open Anyway button**: open Luna once more, then go straight to Privacy & Security.
- **Luna opens and closes at once**: another Luna may already be running. Luna runs one copy at a time.

Apple's own description of this approval is at
[support.apple.com/en-us/102445](https://support.apple.com/en-us/102445).

## Set up Luna

The first time Luna opens it sets up its tools by itself and walks through a short setup. You can skip
the walkthrough and return through **Help › Luna Setup…**. The only parts that need you are connecting
an Apple Account, and an enrollment that must already exist on the Mac.

1. **Check this Mac.** Apple silicon and macOS 14 or later.
2. **Set up installation**, which has three parts:

   | Part | What it is |
   | --- | --- |
   | Tools | `ipatool` and UnfairPlay are inside Luna. The first time it opens, Luna checks each against a SHA-256 built into the app and sets it up in a private folder. You do nothing. If an included copy can't be set up, **Download** fetches the same release from GitHub. |
   | Apple Account | **Connect…** opens `ipatool`'s own sign-in in Terminal. Type your Apple Account and its verification code there, not in Luna. Luna only learns whether a session exists. |
   | Enrollment | A private file saved on this Mac that preparation needs. Luna can use one that exists. It can't create one. |

   ![Setup on a Mac that has no saved enrollment](screenshots/onboarding-setup.png)

3. **Explore Luna.**

## What works on a new Mac

A Mac that has never had a Luna preparation enrollment can:

- search the App Store and read listings,
- see and manage the apps already on it, including protection, notes, export and update checks,
- check for new Luna releases.

It can't install an app, because installing needs an enrollment and Luna can't create one. The setup
screen, **Settings › Installation** and the install window all say so.

Luna dropped enrollment creation after a security review found that it ran a helper as administrator
from a folder any process of yours could write to. A replacement needs a redesign and an independent
review, which hasn't happened. See [Security review](SECURITY_REVIEW.md).

On a Mac that already has an enrollment, for example the one Luna was developed on, a reinstall or an
upgrade keeps working. **Never delete** `~/Library/Application Support/Luna/Preparation`: Luna
can't recreate what it holds.

## Update Luna

Luna tells you when a newer version exists. See [Updating Luna](UPDATING.md). To update, quit Luna,
open the new disk image, drag Luna to Applications and choose **Replace**, then approve the new copy
once as described above. Your settings, installed apps and preparation files stay where they are.

## Remove Luna

1. Quit Luna and drag it from Applications to the Trash.
2. To remove its data as well, delete `~/Library/Application Support/Luna`. **That folder includes
   the saved enrollment.** On a Mac where Luna can't create a new one, deleting it ends installing
   apps there for good. Apps Luna installed stay in Applications; remove them like any other app.
3. Delete the update token, if you saved one, in **Keychain Access** by searching for `Luna update token`.
