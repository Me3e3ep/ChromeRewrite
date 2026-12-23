# Third-party notices

## Public Suffix List

`crates/shell/native/KnownTLDs.h` lists the top-level labels of the ICANN section of the [Public Suffix List](https://publicsuffix.org/list/). The browser uses it to decide whether typed text such as `example.com` is an address. The labels were extracted on 2026-12-23 from `public_suffix_list.dat` at publicsuffix/list commit `823beb1425def931c8b0b170a6bc33b424c3f9b0`, the copy shipped in OpenJDK 25.0.4.

The Public Suffix List is subject to the terms of the Mozilla Public License, v. 2.0. If a copy of the MPL was not distributed with this file, you can obtain one at https://mozilla.org/MPL/2.0/. The source of the list is available at https://github.com/publicsuffix/list. `KnownTLDs.h` is a derivative of the list and is available under the same license.
