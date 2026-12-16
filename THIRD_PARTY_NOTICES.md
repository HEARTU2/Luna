# Third-party notices

Luna's [project license](LICENSE) covers project-owned material. The components below retain
their own licenses. Review the [versioned inventory](LICENSES/README.md) for upstream sources,
exact versions, source copyright lines, license and notice texts, and SHA-256 checksums.

## Executables in Luna

| Component | License and attribution | Source |
| --- | --- | --- |
| ipatool 2.8.1, macOS arm64 | MIT, © 2021 Majd Alfhaily. The release binary contains Go, linked modules, and an embedded SDK payload, described below. | [Tagged license](LICENSES/ipatool-2.8.1/LICENSE) and [upstream release](https://github.com/majd/ipatool/releases/tag/v2.8.1) |
| UnfairPlay 0.4.0, Darwin arm64 | MIT, © 2021 Majd Alfhaily in the top-level text. UnfairPlay's notice also credits the ipatool project and the DrWhax fork through commit `60208cf`, SideChannelMarvels' Apache-2.0 DarkPhoenix, and Josh Daneshrad's MIT-licensed macOSFairFree. Adaptation revisions for DarkPhoenix and macOSFairFree are unspecified in the tagged notice. | [Tagged license](LICENSES/unfairplay-0.4.0/LICENSE), [NOTICE](LICENSES/unfairplay-0.4.0/NOTICE), [DarkPhoenix license](LICENSES/unfairplay-0.4.0/LICENSE-DARKPHOENIX.txt), [macOSFairFree license](LICENSES/unfairplay-0.4.0/LICENSE-MACOSFAIRFREE.txt), and [upstream release](https://github.com/DrWhax/unfairplay/releases/tag/v0.4.0) |
| Go runtimes | BSD-3-Clause, © The Go Authors. ipatool contains Go 1.26.5 and UnfairPlay contains Go 1.26.0. | [Go 1.26.5 license and patent grant](LICENSES/go1.26.5/) and [Go 1.26.0 license and patent grant](LICENSES/go1.26.0/) |

UnfairPlay's upstream release archive includes its adapted-code notices and separate license texts.
Since 1.0.0 Luna carries the inventory in the signed app at `Contents/Resources/LICENSES`. The 0.5.1
DMG carried the two helpers' top-level MIT texts.

## Linked dependencies

The [versioned inventory](LICENSES/README.md) is based on Go build metadata in the exact shipped
binaries. It records 67 module entries for ipatool and three for UnfairPlay. UnfairPlay links
Cobra 1.10.2, pflag 1.0.9, and plist 1.0.1. Two entries are shared with ipatool, which uses pflag
1.0.10.

Preserve the applicable MIT, BSD, and Apache license texts and attributions. Apache-2.0 also
requires carrying applicable upstream NOTICE content. Review mixed-license modules and nested
notices at file level when assembling a binary notice set.

| Component in ipatool | Applicable terms | Release preparation |
| --- | --- | --- |
| HashiCorp `golang-lru/v2` 2.0.7 | HashiCorp's MPL-2.0 license and a BSD notice for Go-derived list code. | The versioned upstream module contains the MPL-covered source and the BSD notice. It is available in the helper source archive and through the Go module proxy. [Tagged license](LICENSES/go-modules/github.com/hashicorp/golang-lru/v2@v2.0.7/LICENSE) and [MPL section 3](https://www.mozilla.org/en-US/MPL/2.0/) |
| Canonical `gopkg.in/retry.v1` 1.0.3 | LGPLv3 with a static and dynamic linking exception, © Canonical Ltd. The exception waives specified combined-work source, application-code, and installation-information requirements. Other applicable terms remain in effect. | The inventory includes the library notice, license, linking exception, and referenced GPLv3 text. The versioned module source is in the helper source archive and available from the Go module proxy. [Tagged license and exception](LICENSES/go-modules/gopkg.in/retry.v1@v1.0.3/LICENSE) and [GPLv3 text](LICENSES/gpl-3.0/COPYING) |
| 1Password Go SDK 0.4.1-beta.1 and its embedded WASM core, build `0040101` | The tagged SDK contains an MIT copyright notice from 1Password. The SDK module's compiled `core.wasm` is byte-identical to the payload in ipatool. | The tagged MIT SDK ships this exact compiled core. The inventory includes the SDK notice and the notices for 69 versioned Rust crates identified in the core. Those observed dependencies include MPL-covered nom-supreme. The upstream SDK does not provide complete core dependency or build-source records. 1Password distinguishes open-source components from service access governed by its terms. [Tagged SDK license](LICENSES/go-modules/github.com/1password/onepassword-sdk-go@v0.4.1-beta.1/LICENSE) · [Upstream embed declaration](https://github.com/1Password/onepassword-sdk-go/blob/v0.4.1-beta.1/internal/extism_core.go) · [1Password terms](https://1password.com/legal/api-sdk-terms-of-service) |
| nom-supreme 0.6.0 (inside the 1Password core) | MPL-2.0. | The exact version identified in the core is in the helper source archive and available through crates.io. [License](LICENSES/1password-wasm-crates/nom-supreme-0.6.0/LICENSE) · [Versioned source](https://static.crates.io/crates/nom-supreme/nom-supreme-0.6.0.crate) |

## Binary provenance and source availability

The helper binaries and top-level licenses match Luna's SHA-256 pins. The bundled ipatool is
byte-identical to the upstream macOS arm64 build artifact for revision
`3e84853e2e5d60540a5022b64895d496910144eb`. That build job checked out the release tag and
generated two Windows executables in the source directory before building for macOS. Those
untracked outputs account for a dirty checkout without requiring source changes. The recorded
Go module checksums match the upstream module archives. [Upstream release run](https://github.com/majd/ipatool/actions/runs/43121304528/job/130867029755) · [Tagged workflow](https://github.com/majd/ipatool/blob/v2.8.1/.github/workflows/release.yml)

Each release's `Luna-<version>-helper-source.zip` contains the versioned archives below with checksums.
Recipients can also download them directly.

- [HashiCorp golang-lru/v2 v2.0.7 source](https://proxy.golang.org/github.com/hashicorp/golang-lru/v2/@v/v2.0.7.zip).
- [Canonical retry v1.0.3 source](https://proxy.golang.org/gopkg.in/retry.v1/@v/v1.0.3.zip).
- [nom-supreme 0.6.0 source](https://static.crates.io/crates/nom-supreme/nom-supreme-0.6.0.crate).

The release page supplies Luna’s source and the helper source archive separately from the DMG.
The shipping decision also depends on the [distribution requirements](docs/DISTRIBUTION.md).

## Platform and CI components

Luna uses Apple frameworks, platform fonts, and system symbols supplied by macOS. It ships no
font files or Apple frameworks and downloads runtime listing artwork from Apple endpoints. The
CI workflow references `actions/checkout` v4.2.2 at commit `11bd71901bbe5b1630ceea73d27597364c9af683`
under GitHub's MIT license. The action is used during CI and is outside the app bundle.
[Actions checkout license](https://github.com/actions/checkout/blob/11bd71901bbe5b1630ceea73d27597364c9af683/LICENSE)
