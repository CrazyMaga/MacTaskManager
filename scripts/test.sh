#!/bin/zsh
set -eu
cd "${0:A:h:h}"
export MACOSX_DEPLOYMENT_TARGET=$(/usr/libexec/PlistBuddy -c 'Print :LSMinimumSystemVersion' Sources/Info.plist)
test_dir=$(mktemp -d "${TMPDIR:-/tmp}/MacTaskManagerTests.XXXXXX")
trap 'rm -rf -- "$test_dir"' EXIT
fixture="$test_dir/TaskPulseFixture.app"
mkdir -p "$fixture/Contents/MacOS" build/tests
cp Sources/Info.plist "$fixture/Contents/Info.plist"
plutil -replace CFBundleIdentifier -string local.jojo.task-manager-test-fixture "$fixture/Contents/Info.plist"
plutil -replace CFBundleName -string TaskPulseFixture "$fixture/Contents/Info.plist"
plutil -replace CFBundleDisplayName -string TaskPulseFixture "$fixture/Contents/Info.plist"
plutil -remove CFBundleIconFile "$fixture/Contents/Info.plist"
xcrun clang -fobjc-arc -O2 -framework AppKit Tests/TestApp.m -o "$fixture/Contents/MacOS/TaskManager"
codesign --force --sign - "$fixture"
xcrun clang -fobjc-arc -O2 -framework AppKit -ISources Tests/Verify.m \
  Sources/{TaskWindow,AppUsage,UsageCharts,MenuBarController}.m -o "$test_dir/verify"
"$test_dir/verify" "$fixture" "$PWD/build/tests/window.png"
