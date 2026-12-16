# Development

Read [AGENTS.md](AGENTS.md) and [Architecture](docs/ARCHITECTURE.md) first. Luna targets Apple silicon
with macOS 14 or later and Swift 6, and uses only the platform SDK and Swift Package Manager.

```sh
./scripts/test.sh                       # offline tests
./scripts/build-app.sh                  # .build/Luna.app, ad-hoc signed, tools included
LUNA_BUNDLE_HELPERS=0 ./scripts/build-app.sh   # quick build without the two tools
./scripts/package-release.sh            # dist/release/Luna-<version>.dmg and its checksum
./scripts/prepare-ui-fixture.sh         # sample-data preview, prints its folder
./scripts/check-private-material.sh     # scans tracked files for secrets, paths and personal addresses
```

`scripts/test.sh` works with the command line tools or Xcode.

`build-app.sh` downloads `ipatool` and UnfairPlay once into `.build/helpers-cache`, from the URLs and
against the SHA-256 values in `Sources/LunaCore/Helpers.swift`, so it needs the network the first time.
To move to a new release of either tool, change its version and digests there (archive, binary and
license) and the tests together. `luna-inspect fetch-helpers <folder>` and `verify-helpers <folder>` are the
commands the scripts use.

## The interface preview

`prepare-ui-fixture.sh` builds a separate app named **Luna QA** with its own bundle identifier, sample
apps, sample search results and a temporary support folder. It never touches your real Luna, your
Applications folders, your Keychain, GitHub or an account. Flags:

| Flag | Effect |
| --- | --- |
| `--welcome` | Open the first-run setup. |
| `--dark` | Dark appearance. |
| `--recovery` | Add an interrupted replacement to Operation Manager. |
| `--update` | Answer the update check with a sample newer release, so the alert and settings can be seen. |
| `LunaFixtureWelcomeStep`, `LunaFixtureAccount`, `LunaFixtureEnrollment` | Info.plist keys, not flags: open setup at a step (0–3), signed in (`signedIn`), and with the enrollment `ready`, `creating` or `notEnrolled`. Used for the setup screenshots. |
| `--progress` | Plays a simulated install in the preview so progress bars can be seen and captured. Nothing is downloaded or installed. |
| `--enrollment-failure` | Signed in, with the enrollment failing as on a Mac that was never enrolled with the App Store, so the failure card, its steps and **Export Log…** can be seen. |
| `--launch-problem` | Show the install sheet for an app that closed right after opening, with a sample crash explanation. |
| `--needs-icloud` | Show the install sheet for an app that closed because it needs iCloud. |
| `--needs-newer-macos` | Show the message for an app that needs a newer macOS. |
| `--captures` | For documentation screenshots: hide tester-only hints, such as the simulated sign-in's trigger words, and fill the sign-in sheet with a sample address. |

The app screenshots in `docs/screenshots` come from this preview. The installer screenshot shows the
packaged DMG window.

## Making a change

- Write the test first and watch it fail. Tests use temporary folders, generated data and injected
  transports; they must not need an account, an administrator prompt, the network or the real Keychain.
- Keep the one installation path described in [AGENTS.md](AGENTS.md).
- Run `./scripts/test.sh` and `./scripts/check-private-material.sh` before you commit.
- Keep credentials, tokens, enrollment files, models, licensed packages, and live account screenshots
  out of the repository.
- Use the [third-party notices](THIRD_PARTY_NOTICES.md) and
  [versioned license inventory](LICENSES/README.md) when reviewing a helper release or its linked code.

To replace the installed Luna on your own Mac, follow the deployment convention in
[AGENTS.md](AGENTS.md): check for active operations, quit Luna normally, keep the old copy, install,
verify the signature and version, and open the result. Releases are described in
[Releasing](docs/RELEASING.md).
