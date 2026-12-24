# Troubleshooting Luna

| Symptom | What to check |
| --- | --- |
| macOS won't open Luna the first time | Luna isn't notarized. Follow [Install Luna](INSTALL.md#open-luna-the-first-time): **Done**, then **Open Anyway** in **System Settings › Privacy & Security**. Stop if macOS says damaged or malware. |
| The setup screen reports a tool that isn't ready | Luna includes both tools and sets them up itself, so this means the included copy failed its check or the private folder can't be written. Quit and reopen Luna. If it persists, open **Settings › Installation** and choose **Download**, or reinstall Luna from a fresh download whose checksum you've verified. |
| An account session is missing or expired | Open **Settings › Apple Account** and choose **Sign In…**. The sheet explains any failure and what to do next. |
| **The email or password is incorrect** | Check Caps Lock (the sheet warns when it's on) and that you use the Apple Account of the App Store on your iPhone or iPad. Reset the password at [iforgot.apple.com](https://iforgot.apple.com) if needed. |
| No verification code arrives | Choose **Didn’t get a code?** in the sheet and get one in **Settings › your name › Sign-In & Security › Two-Factor Authentication › Get Verification Code** (Mac: **System Settings › your name › Sign-In & Security**). Or choose **Send a New Code**. |
| Luna asks for a code even with a wrong password or unknown account | Expected: Apple asks for the code before it checks the email and password, and doesn't say which is wrong. If no code pops up on your devices within a few seconds, choose **Check Email and Password**. On a Mac that has signed in before, Apple usually skips the code, so a code request there usually means the details are wrong. |
| **Apple didn’t accept the sign-in** | Either the email or password, or the code, was wrong. If no code popped up, fix the email or password (**Edit Details**). Otherwise choose **Send a New Code** and enter the newest one right away. After several failures, wait 15 minutes: Apple can lock sign-in for a while. |
| Sign-in shows **Setting up sign-in on this Mac** for minutes | Normal for the first sign-in on a Mac. Keep the sheet open. If it stops with **Luna can’t reach Apple**, check the network, VPN, content filter or DNS. |
| **Luna couldn’t save the sign-in** | macOS asked whether `ipatool` may use the Keychain and it was refused or missed. Sign in again and choose **Always Allow**. |
| A paid app cannot be downloaded | Check whether the account already owns it and whether the storefront matches the listing. Review the official listing in the App Store. |
| **No saved enrollment**, or Install is greyed out | Click **Create Enrollment…** in **Settings › Installation** and enter an administrator password. If it fails with **This Mac isn’t enrolled with the App Store yet**, install any free **iPhone or iPad app** from the Mac App Store (Luna links a small one), open it once, then try again. A regular Mac app doesn’t enroll the Mac. For any other failure, follow the steps Luna shows and use **Export Log…**. Never delete `~/Library/Application Support/Luna/Preparation` on a Mac that has one. |
| **The app is still running** | Save your work in that app, quit it and run the update again. |
| An IPA is rejected | Obtain a fresh, authorized package and check the bundle identifier and version. Luna rejects malformed archives, unsupported code and mismatched identities. |
| A download stalls or storage is low | Check the network and free storage. After the Mac wakes, a download can sit still for a minute or two before it continues. **Try Again** is available for selected transient failures before installation. |
| An app "couldn't be compared" | Some apps number themselves differently from the App Store (Waymo calls itself 2.0.0 while the store lists 157). Luna compares the App Store's own version of what it installed, or, for an older install, when the current listing was released compared with when Luna downloaded the app. An app installed from an IPA file with no store version can't be compared; the summary names it. Check again after updating to Luna 1.0.0 to replace an older saved result. |
| An update is excluded | Check that there is one clear installed copy, comparable versions, a supported listing, and no protection or running process. Run a fresh catalog check before batch review. |
| Installation needs review | Open **Operation Manager** and inspect the status. Refresh Installed Apps and review the destination and any retained copy in Finder. Leave ambiguous copies in place for independent inspection. |
| An installed app says it **cannot be opened because of a problem** | Open Luna: it checks the apps it installed each time it opens and repairs one that can't find its libraries, then says which it fixed. Apps that are running or protected are skipped. Open the app again. If it still fails, install it again from Luna, which applies the same fix and then explains any crash on the install sheet. |
| The install sheet says **This app closed because macOS is missing something it needs** | The app uses a library or framework this Mac doesn't have, and it's needed when the app starts, so it can't be linked weakly. A newer macOS or Luna may help. **Copy Details** has the library's name. |
| The install sheet says **This app closed because it needs iCloud** | The app uses iCloud as soon as it opens, and macOS allows that only with a permission Apple grants the developer. Apps Luna installs don't have it, so installing again won't help. Luna shows this only when macOS logged it as the reason. |
| The install sheet says **This app closed itself right after opening** | The app checked for something and stopped. Usually that's an iPhone-only service such as iCloud or Apple Account sign-in for apps. Many such apps only work from the App Store's own **iPhone & iPad Apps** section. |
| **needs macOS 26 or later** (or another version) | The app requires a newer iOS than this Mac's macOS can run. Update macOS in **System Settings › General › Software Update**, then install it again. |
| An app changed after Luna repaired it | The original is in `~/Library/Application Support/Luna/Repair Backups`. Quit the app, move the repaired copy to the Trash and drag the original back to Applications, then turn on **Protect from replacement and removal** for it, or Luna repairs it again the next time it opens. History shows **Repaired to open on this Mac** for each repair. |
| A launched app fails to sign in or crashes | Consult its **Get Info > More Actions > Troubleshoot Sign-In…**. A successful launch provides no evidence about sign-in, saved data or long-term compatibility. |
| Alerts stay off | Check Luna’s permission in macOS System Settings. Scheduled checks run while Luna is open. |
| "Luna can’t see its releases" | Check access to the configured repository. If it requires authorization, review your read-only token in **Settings › Software Update**. See [Updating Luna](UPDATING.md). |
| "GitHub rejected the saved token" | The token expired, was revoked or was pasted incompletely. Make a new one from the same page. |
| macOS asks whether `ipatool` may use the Keychain after an update | The update includes a new `ipatool`, and your sign-in is saved in the Keychain. Enter your Mac password and choose **Always Allow**. |
| macOS asks to let Luna use the Keychain after an update | Each ad-hoc build has a new signature. Choose **Always Allow**, or refuse and Luna checks without the token. |
| No update alert appears | **Check for Luna updates automatically** may be off, the version may be skipped (**Alert Me Again** in Settings), or another sheet is open. **Luna › Check for Luna Updates…** always answers. |

## Restoring a previous copy by hand

Do this only for an operation marked **Needs review**, after reading its **Destination** and
**Previous copy** lines in Operation Manager.

1. Quit Luna and the affected app.
2. In Finder, choose **Go > Go to Folder** and open the folder shown. Press Shift-Command-Period to
   show hidden items. The previous copy starts with `.luna-old-`.
3. If something is at the destination, move it to a folder of your own, outside Applications. Don't
   delete it.
4. Rename the previous copy to the destination's name.
5. Open the app and check it. Restoring the bundle doesn't restore data the newer version changed.

If two previous copies exist, or you're unsure which is which, move nothing. To clear a reviewed
record, quit Luna and move its `.json` file out of
`~/Library/Application Support/Luna/Preparation/Operations` into a folder where you keep it.

Keep SIP, AMFI, Gatekeeper, FileVault and Secure Boot enabled. Review normal macOS prompts.
Technical details in Luna show a stage and short explanation. When requesting support, share the
Luna version, macOS version, operation stage and a sanitized message. Keep credentials, full
authentication addresses, enrollment material, app packages and app data private.

A missing recorded backup, an unmatched artifact, or an unresolved operation needs independent
inspection. A confirmed replacement or a Mark Reviewed acknowledgement is not proof that the
previous copy is redundant. Luna does not currently provide a backup reclamation action.
