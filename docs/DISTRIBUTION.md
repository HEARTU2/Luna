# Distribution

## Where Luna is shared

Luna 0.5.0 is published only to a **private** GitHub repository owned by its author. Nobody else has
access unless the owner invites them. That is a deliberate limit, not a stage on the way to a public
release.

## Before sharing more widely

These questions are open and need the owner's decision and an independent review. Don't make the
repository public, post a download, or give the app to someone else until they're settled.

- **Protected content.** Luna prepares App Store packages with a third-party tool that removes their
  copy protection. Whether sharing that is allowed depends on the country, on Apple's terms and on
  the licenses of the apps. This project hasn't had a legal review.
- **Third-party tools.** The disk image contains `ipatool` and UnfairPlay, both MIT-licensed, so giving
  the image to anyone redistributes them. Their license texts travel with them and in
  [Notices](../NOTICE.md). Neither has been audited, and the protected-content question above applies
  to UnfairPlay in particular.
- **Apple materials.** Listing artwork and the product names belong to their owners. Check Apple's
  [Search API terms](https://performance-partners.apple.com/search-api) and
  [marketing guidelines](https://developer.apple.com/app-store/marketing/guidelines/) before showing them
  publicly. The screenshots in this repository use sample apps.
- **Signing.** A public release would need a Developer ID signature and notarization. Luna 0.5.0 has
  neither, and its documents say so.
- **Preparation files.** Never include saved accounts, enrollment files, preparation models, licensed
  packages, receipts or the private history in anything you share.

## Installation documents

Installation instructions must describe the real signature and use Apple's per-app approval for a
trusted, verified build. Stop on a malware or damaged-app warning.
[Apple's Mac approval procedure](https://support.apple.com/en-us/102445).
