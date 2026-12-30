#!/bin/bash
set -euo pipefail
args=(-quiet -project Rillcut.xcodeproj -scheme Rillcut -derivedDataPath .build -jobs 3 COMPILER_INDEX_STORE_ENABLE=NO)
run_xcode() {
  if ! xcodebuild "${args[@]}" "$@" > .build.log 2>&1; then
    python3 Tools/verify.py .build.log
    grep -E 'error:|fatal error|failed|failed to|FAIL|not found|XCTAssert|Encountered|unexpected|Failure|timed out' .build.log | sort -u | head -120 || true
    exit 1
  fi
  python3 Tools/verify.py .build.log
  grep -Ei 'Test (Case|Suite)|Executed [0-9]|warning:.*(conform|isolation|crash|infinite|failed)' .build.log | sort -u | head -60 || true
}
case "$1" in
  simulator)
    run_xcode -destination 'generic/platform=iOS Simulator' -configuration Debug ARCHS=arm64 ONLY_ACTIVE_ARCH=YES SWIFT_COMPILATION_MODE=wholemodule build-for-testing
    ;;
  test)
    xcrun simctl bootstatus "$SIM" -b
    run_xcode -destination "platform=iOS Simulator,id=$SIM" -configuration Debug ARCHS=arm64 ONLY_ACTIVE_ARCH=YES -parallel-testing-enabled NO -resultBundlePath .build/tests.xcresult test-without-building
    xcrun xcresulttool get test-results summary --path .build/tests.xcresult | python3 -c 'import sys,json; s=json.load(sys.stdin); print("Passed",s["passedTests"],"Failed",s["failedTests"]); assert s["passedTests"]>=15 and not s["failedTests"]'
    xcrun xcresulttool export attachments --path .build/tests.xcresult --output-path .build/attachments >/dev/null 2>&1 || true
    if [ -d .build/attachments ]; then
      find .build/attachments -name '*.png' -exec cp {} out/ \;
      find .build/attachments -name '*.mp4' -exec cp {} out/ \;
    fi
    ;;
  package)
    run_xcode -destination 'generic/platform=iOS' -configuration Release CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO build
    app=.build/Build/Products/Release-iphoneos/Rillcut.app
    plutil -lint "$app/Info.plist"
    lipo -archs "$app/Rillcut" | grep arm64
    test ! -e "$app/embedded.mobileprovision"
    mkdir -p .build/Payload
    ditto "$app" .build/Payload/Rillcut.app
    (cd .build && zip -q -r -X ../out/Rillcut.ipa Payload)
    unzip -tq out/Rillcut.ipa
    ;;
esac
