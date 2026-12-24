# Install Luna

## Requirements

- A Mac with Apple silicon (M1 or later).
- macOS 14 Sonoma or later. Luna checks this and tells you if the Mac doesn't qualify.
- About 60 MB for Luna, which includes its two tools. Apps you install need their own space; Luna warns when a download won't fit.

## Why macOS asks you to approve Luna

Luna is ad-hoc signed and unnotarized. The signature lets macOS check the bundle's signed contents.
Publisher identity is unverified, so macOS may ask you to approve a verified copy the first time
you open it.

You approve Luna with a normal macOS control. You never need to turn off Gatekeeper, System Integrity
Protection or any other protection, and Luna doesn't ask you to.

## Download from GitHub

1. Open Luna's [Releases](https://github.com/HEARTU2/Luna/releases) page and choose the newest release.
2. Under **Assets**, download `Luna-<version>.dmg` and `Luna-<version>.dmg.sha256`.
3. Open Terminal, go to the folder that holds both files and run:

   ```sh
   shasum -a 256 -c Luna-1.2.1.dmg.sha256
   ```

   It prints `Luna-1.2.1.dmg: OK`. Use the version you downloaded. If it prints anything else, delete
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
  Trash and check for a trusted download. A checksum confirms a match with the expected file.
- **No Open Anyway button**: open Luna once more, then go straight to Privacy & Security.
- **Luna opens and closes at once**: another Luna may already be running. Luna runs one copy at a time.

Apple's own description of this approval is at
[support.apple.com/en-us/102445](https://support.apple.com/en-us/102445).

## Set up Luna

The first time Luna opens it sets up its tools by itself and walks through a short setup. You can skip
the walkthrough and return through **Help › Luna Setup…**. The only parts that need you are connecting
an Apple Account and creating the enrollment.

1. **Check this Mac.** Apple silicon, macOS 14 or later, an administrator account, 2 GB of free space
   and an iPhone or iPad app from the Mac App Store. Anything missing is marked with what to do.

   ![Check this Mac](screenshots/onboarding.png)

2. **Set up installation**, which has three parts:

   | Part | What it is |
   | --- | --- |
   | Tools | `ipatool` and UnfairPlay are inside Luna. The first time it opens, Luna checks each against a SHA-256 built into the app and sets it up in a private folder. You do nothing. If an included copy can't be set up, **Download** fetches the same release from GitHub. |
   | Apple Account | **Sign In…** opens Luna's sign-in sheet. Enter your Apple Account, password and the verification code Apple sends. The first sign-in on a Mac can take a few minutes. **Didn’t get a code?** shows how to get one from Settings. |
   | Enrollment | A private file saved on this Mac that preparation needs. **Create Enrollment…** makes it with one administrator password. See below. |

   ![Setup on a Mac with no App Store iPhone app yet, showing the step-by-step guide](screenshots/onboarding-setup.png)

3. **Explore Luna.**

## Create the enrollment

Preparing an app needs this Mac's App Store enrollment, which only an administrator can read. Click
**Create Enrollment…** in setup or **Settings › Installation** and enter an administrator password.
Luna asks only when you click; an install never asks.

While you approve it, root:

1. makes a new folder that only root can open,
2. copies UnfairPlay into it and checks that copy against the SHA-256 built into Luna, refusing to
   run anything else,
3. runs `unfairplay export-enrollment` into that folder, hands the snapshot back to Luna and deletes
   the folder.

![The setup step with the enrollment ready](screenshots/onboarding-enrollment-ready.png)

Luna then saves the snapshot as a 0600 file in its 0700 preparation folder. It never leaves the Mac.
If a snapshot exists but is unusable, Luna keeps it beside the new one as
`enrollment.snapshot.unusable`.

Before the export, macOS must have enrolled this Mac with the App Store. That happens the first time
an **iPhone or iPad app** from the Mac App Store is installed and opened; a regular Mac app doesn't
count. Luna checks for one and, if none is installed, shows a step-by-step guide with a link to a small
free app. If the export still fails, Luna shows the cause, what to try, and an **Export Log…** button.
The log is also saved to `~/Library/Logs/Luna/Enrollment.log`.

![An enrollment failure with steps](screenshots/enrollment-failure.png)

When everything is ready, **Settings › Installation** shows three green marks:

![Installation settings with everything ready](screenshots/settings-installation.png)

Until an enrollment exists, Luna can search the App Store, manage installed apps and check for
updates, but Install and Update stay greyed out.

A reinstall or update of Luna leaves the saved enrollment in its application support folder.
Keep `~/Library/Application Support/Luna/Preparation` if you need to install apps. Luna can create a
new enrollment, but saved models are rebuilt one app at a time.

## Update Luna

Luna tells you when a newer version exists. Choose **Install and Relaunch** and it downloads, verifies
and installs the update, then reopens. See [Updating Luna](UPDATING.md).

To update by hand, or from a version before 1.1.2, quit Luna, open the new disk image, drag Luna to
Applications and choose **Replace**, then approve the new copy once as described above.

Either way, your settings, installed apps and preparation files stay where they are. The first time
Luna 1.2.0 opens, it also checks the apps earlier versions installed and repairs any that can't open.

## Remove Luna

1. Quit Luna and drag it from Applications to the Trash.
2. To remove its data as well, delete `~/Library/Application Support/Luna`. **That folder includes
   the saved enrollment**, the originals of repaired apps and earlier copies of Luna. Installing apps
   again later needs a new enrollment. Apps Luna installed stay in Applications; remove them like any other app.
3. Delete the folder `~/Library/Logs/Luna` if it exists.
4. Delete the update token, if you saved one, in **Keychain Access** by searching for `Luna update token`.
