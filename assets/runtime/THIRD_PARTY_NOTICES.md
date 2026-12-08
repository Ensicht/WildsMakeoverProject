# Third-party Notices

License paths in this document describe the source tree. In the binary release,
this notice and the third-party license files are together in `licenses/`;
the project `LICENSE` remains beside the installable ZIP.

Wilds Makeover Project and incorporated BoneSystemForNPC code by Laz are
licensed under the MIT terms in LICENSE, Copyright (c) 2026 Laz.
The project license does not relicense third-party software or game assets.

## REFramework

`vendor/framework/REFramework/include/reframework/API.h` is from praydog/REFramework, commit
`a0e9010fb0449dc9d824b5978ee759eeaf50f7c6`.

Source: https://github.com/praydog/REFramework

Header SHA-256: `f63a424ee8ae162d1086b3baab5fa5a78a8a9aa25f0c82644e5775e523100394`

Its original MIT notice is retained at `licenses/REFramework.txt` and reproduced
below for binary distributions that do not include the development tree:

MIT License

Copyright (c) 2019 praydog

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in
all copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL
THE AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN
THE SOFTWARE.

## Optional skeleton providers

The BoneSystem edition interoperates with the original BoneSystem.
The UBS edition interoperates with Dimcirui's Unified Bone System.
Obtain the provider separately when using an appearance that needs it.
Provider binaries and author appearance mods are distributed by their
respective authors.

## ArmorVariantManager

WMP follows the data conventions of Monkeysama's ArmorVariantManager.
The upstream project and its MIT notice are available at
https://github.com/Monkeysama/ArmorVariantManager/tree/MHWS-Beta.
Install ArmorVariantManager separately when using its configuration source.

## WMP Compatibility Components

Both editions ship LifetimeGuard 1.0.0 and the WMP ShapeKeySystem
compatibility component 1.1.0. The BoneSystem edition also ships
BoneSystemLookupFix 1.0.0. Their notices are collected under
licenses/LifetimeGuard/, licenses/WMPSKSCompatibility/ and, in the
BoneSystem edition, licenses/BoneSystemLookupFix/. ShapeKeySystem
itself is supplied by its author.

The public-SDK native helpers use REFramework and Lua headers. The
AVM and SKS helpers also link the compatible Lua runtime. See
licenses/REFramework.txt and licenses/Lua.txt.

## Build dependencies

WMPStockFaceGate statically links Zydis and Zycore for optional read-only
array-length code inspection. Both use the MIT license; their complete notices
are retained at `licenses/Zydis.txt` and `licenses/Zycore.txt`.

WMPStaticSession uses the nlohmann JSON for Modern C++ 3.9.1 header under the MIT license.
See licenses/nlohmann-json.txt.

Python, Windows SDK, MSVC and LLVM-MinGW are supplied by the developer.
Runtime licenses for the statically linked toolchain remain at
`licenses/LLVM-MinGW.txt`, `licenses/MinGW-w64.txt`,
`licenses/MinGW-w64-runtime.txt` and `licenses/winpthreads.txt`.

Zstandard 1.6.0 supplies the PAK mesh decompressor under its BSD license.
See https://github.com/meta/zstd/releases/tag/v1.6.0 and Zstandard-LICENSE.txt.
