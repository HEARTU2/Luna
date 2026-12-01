# Distribution

Luna's [project license](../LICENSE) covers project-owned material. The bundled executables have
their own [licenses and redistribution requirements](../THIRD_PARTY_NOTICES.md). A Luna disk image
that carries ipatool and UnfairPlay redistributes both programs.

## Release requirements

- **Helper notices and source access.** Verify the exact helper bytes, all applicable license and
  notice files, and the source availability required by the linked components. Review the status
  in [Third-party notices](../THIRD_PARTY_NOTICES.md) before wider distribution.
- **Protected content.** UnfairPlay performs FairPlay preparation for authorized App Store packages.
  Review applicable anti-circumvention law, the [Apple Media Services terms](https://www.apple.com/legal/internet-services/itunes/us/terms.html),
  and app licenses before making the full source or binary publicly available. An app license and
  a software copyright license address different permissions.
- **Apple materials.** Review use of runtime listing artwork and store links against the
  [Search API terms](https://developer.apple.com/library/archive/documentation/AudioVideo/Conceptual/iTuneSearchAPI/index.html)
  and [App Store marketing guidance](https://developer.apple.com/app-store/marketing/guidelines/).
  Repository screenshots use synthetic app artwork.
- **Signing and first launch.** The current disk images carry ad-hoc signed, unnotarized builds.
  Follow [Install Luna](INSTALL.md) for Apple's per-app approval flow and keep macOS protections
  enabled. Treat malware or damaged-app warnings as a reason to stop and verify the download.
- **Private material.** Exclude saved accounts, enrollment files, preparation models, licensed
  packages, operation receipts, recovery copies, and development logs. Review Git history,
  release notes, Actions logs, and older release assets before any visibility change.

See [Releasing Luna](RELEASING.md) for artifact verification.
