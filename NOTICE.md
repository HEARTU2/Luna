# Notices

Luna is copyright © 2026 Sam B. HEARTU2 and licensed under the GNU General Public License, version 3 or
later. See [LICENSE](LICENSE).

## Tools included in Luna

The Luna disk image includes two programs made by others, unchanged, inside the app at
`Contents/Resources/Helpers`. Luna downloads each from its official GitHub release when the app is
built, refuses it unless it matches a SHA-256 pinned in Luna's source, and checks it again before using
it. Each runs as a separate process. Each is under the MIT license, and the license text published with
that release is kept beside the program as `<name>-LICENSE.txt`.

| Tool | Version | Source | Used for |
| --- | --- | --- | --- |
| ipatool | 2.8.1 | https://github.com/majd/ipatool | Apple Account session and app downloads |
| UnfairPlay | 0.4.0 | https://github.com/DrWhax/unfairplay | Preparing a downloaded package to run on a Mac |

Both releases publish this license text, which names its copyright holder as shown:

```
MIT License

Copyright (c) 2021 Majd Alfhaily

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
```

Handing the disk image to someone else gives them these programs. See
[docs/DISTRIBUTION.md](docs/DISTRIBUTION.md).

## Trademarks

Apple, App Store, iPhone, iPad, Mac, macOS and Keychain are trademarks of Apple Inc. GitHub is a
trademark of GitHub, Inc. Luna is an independent project and is not affiliated with, sponsored by or
endorsed by either company.

## Artwork

The Luna icon is drawn by `scripts/make-icon.swift`. Sample app artwork in the screenshots is drawn by
the preview itself. Real App Store artwork that Luna shows while you search belongs to its publishers
and is loaded from Apple's servers, not stored in this repository.
