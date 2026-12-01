# Security

## Reporting a problem

Report vulnerabilities privately. Use **Report a vulnerability** on the repository's **Security**
tab if it is available. Otherwise, use a private channel you already have with the maintainer.
Use [GitHub Issues](https://github.com/HEARTU2/Luna/issues) for non-security bugs.

Include the Luna version (**Settings › About**), your macOS version, the step where it happened and a
reproduction with credentials, account identifiers, full authentication addresses, app packages and
private preparation files removed.

## What Luna does about security

- It requests no administrator access. A review in November 2026 found that an earlier build ran a
  helper as administrator from a folder you could write to; that step was removed.
- SIP, AMFI, Gatekeeper, FileVault and Secure Boot stay on. Luna never removes quarantine, never
  asks you to switch a protection off, and never force-quits an app.
- The two tools it uses are pinned by version and SHA-256, shipped inside the app, copied to a new
  private file only after they match, and checked again before every run.
- It has no telemetry and no account of its own. The update token, if you save one, lives in your
  Keychain and goes only to `api.github.com`.
- Archives, executables, catalog replies and release notes are treated as untrusted and bounded.

Luna is ad-hoc signed and not notarized, which is a different thing from Developer ID signing. See
[Install Luna](docs/INSTALL.md).

## What hasn't been established

Luna has had a source review and local verification. An independent audit of Luna and its
bundled tools remains open. See the [security review](docs/SECURITY_REVIEW.md) and
[Privacy](docs/PRIVACY.md).
