#!/bin/bash
# Exercise the actual Release objects, with a test entry point and an invisible window.
set -eu
cd "$(dirname "$0")/.."
derived="$PWD/build/DerivedData"
xcodebuild -quiet -project creevey.xcodeproj -scheme "Phoenix Slides" -configuration Release \
    -destination "platform=macOS,arch=$(uname -m)" -derivedDataPath "$derived" MACOSX_DEPLOYMENT_TARGET=12.0 \
    PHOENIX_BUNDLE_ID=local.PhoenixSlidesViewer REGISTER_WITH_LAUNCH_SERVICES=NO CODE_SIGN_IDENTITY=- ONLY_ACTIVE_ARCH=YES build
objects="$derived/Build/Intermediates.noindex/creevey.build/Release/Phoenix Slides.build/Objects-normal/$(uname -m)"
grep -v '/main.o$' "$objects/Phoenix Slides.LinkFileList" > build/ViewerObjects
xcrun clang Tests/MakeTestDNG.c -o build/MakeTestDNG
build/MakeTestDNG > build/ViewerFixture.dng
for test in Tests/*Tests.m; do
    executable="build/$(basename "$test" .m)"
    xcrun clang -fobjc-arc -fmodules -fmodules-cache-path="$derived/ModuleCache.noindex" \
        -mmacosx-version-min=12.0 -I. -Iexiftags -Ilibjpeg -framework Cocoa \
        Tests/TestSupport.m "$test" -filelist build/ViewerObjects libjpeg/libjpeg.a -o "$executable"
    "$executable"
    if [[ "$test" == Tests/FitTests.m ]]; then
        # Simulate upgrades from each of the existing sizing preferences.
        "$executable" -slideshowActualSize YES
        "$executable" -slideshowScaleUp YES
    fi
done
