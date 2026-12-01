# Troubleshooting Luna

| Symptom | What to check |
| --- | --- |
| macOS won't open Luna the first time | Luna isn't notarized. Follow [Install Luna](INSTALL.md#open-luna-the-first-time): **Done**, then **Open Anyway** in **System Settings › Privacy & Security**. Stop if macOS says damaged or malware. |
| The setup screen reports a tool that isn't ready | Luna includes both tools and sets them up itself, so this means the included copy failed its check or the private folder can't be written. Quit and reopen Luna. If it persists, open **Settings › Installation** and choose **Download**, or reinstall Luna from a fresh download whose checksum you've verified. |
| An account session is missing or expired | Use **Settings › Apple Account** to check or reconnect. Enter credentials only in the helper’s own prompt. |
| A paid app cannot be downloaded | Check whether the account already owns it and whether the storefront matches the listing. Review the official listing in the App Store. |
| **No saved enrollment**, or the install buttons explain that installing is off | Luna can't create an enrollment (it ran a helper as administrator and was removed for security). A Mac that never had one can search and manage apps but not install them. Never delete `~/Library/Application Support/Luna/Preparation` on a Mac that has one. |
| **The app is still running** | Save your work in that app, quit it and run the update again. |
| An IPA is rejected | Obtain a fresh, authorized package and check the bundle identifier and version. Luna rejects malformed archives, unsupported code and mismatched identities. |
| A download stalls or storage is low | Check the network and free storage. **Try Again** is available for selected transient failures before installation. |
| An update is excluded | Check that there is one clear installed copy, comparable versions, a supported listing, and no protection or running process. Run a fresh catalog check before batch review. |
| Installation needs review | Open **Operation Manager** and inspect the status. Refresh Installed Apps and review the destination and any retained copy in Finder. Leave ambiguous copies in place for independent inspection. |
| A launched app fails to sign in or crashes | Consult its **Get Info > More Actions > Troubleshoot Sign-In…**. A successful launch provides no evidence about sign-in, saved data or long-term compatibility. |
| Alerts stay off | Check Luna’s permission in macOS System Settings. Scheduled checks run while Luna is open. |
| "Luna can’t see its releases" | Check access to the configured repository. If it requires authorization, review your read-only token in **Settings › Software Update**. See [Updating Luna](UPDATING.md). |
| "GitHub rejected the saved token" | The token expired, was revoked or was pasted incompletely. Make a new one from the same page. |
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
