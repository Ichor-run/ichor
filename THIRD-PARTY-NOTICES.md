# Third-Party Notices

Ichor is compiled with the Blood programming language (`v0.0.19`) and links the following third-party software.

## Blood Standard Library & Official Packages

Packages locked in `package.lock` (`bsqlite`, `http`, `schedule`, `tls`, `tls.io`) and the Blood runtime/standard library are distributed under the MIT License:

```text
MIT License

Copyright (c) 2026 Anomaly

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

See Blood's own `THIRD-PARTY-NOTICES.md` in [github.com/anomalyco/blood](https://github.com/anomalyco/blood) for permissive notices embedded by the Blood toolchain (Unicode License V3, Apache-2.0, BSD, MIT, and FDLIBM).

## Dynamically Linked System Libraries

- `libcurl` (MIT/curl permissive license)
- `zlib` (zlib permissive license)
- OpenSSL 3 on Linux (Apache License 2.0)
- Apple `Security.framework` on macOS (system framework)

## Embedded Fonts

- `Instrument Serif` (SIL Open Font License 1.1, used in the `ichor.run` public landing page)
- `IBM Plex Mono` / `IBM Plex Sans` (SIL Open Font License 1.1, if bundled in public pages)
