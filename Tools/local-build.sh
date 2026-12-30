#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
D="$HOME/.swiftpm/swift-sdks/darwin.artifactbundle"
SDK="$D/Developer/Platforms/iPhoneOS.platform/Developer/SDKs/iPhoneOS.sdk"
RES="$D/Developer/Toolchains/XcodeDefault.xctoolchain/usr/lib/swift"
work=.build/local
mkdir -p "$work"
export PATH="$D/toolset/bin:$PATH"
swiftc -parse-as-library -target arm64-apple-ios17.4 -sdk "$SDK" -resource-dir "$RES" \
    -Xfrontend -enable-cross-import-overlays -Osize -whole-module-optimization \
    -module-name Rillcut -swift-version 5 -use-ld="$D/toolset/bin/ld64.lld" \
    -Xlinker -dead_strip_dylibs -Xlinker "$RES/../clang/21/lib/darwin/libclang_rt.ios.a" \
    -Xlinker -arch -Xlinker arm64 -Xlinker -platform_version -Xlinker ios -Xlinker 17.4 -Xlinker 27.0 \
    -file-prefix-map "$PWD"=. -file-prefix-map "$HOME"=. \
    -Xlinker -dead_strip -Xlinker -no_adhoc_codesign \
    -Xlinker -rpath -Xlinker @executable_path/Frameworks \
    Rillcut/*.swift -o "$work/Rillcut" 2> "$work/diagnostics.log" || {
      grep -E 'error:|ld64.lld:|fatal |undefined symbol' "$work/diagnostics.log" | head -65
      exit 1
    }
file "$work/Rillcut"
llvm-objdump --macho --dylibs-used "$work/Rillcut" > "$work/linked.txt"
grep -E 'AVFoundation|SwiftUI|Speech|CryptoKit' "$work/linked.txt"
