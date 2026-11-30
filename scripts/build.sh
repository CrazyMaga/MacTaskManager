#!/bin/zsh
set -eu
cd "${0:A:h:h}"
root_dir="$PWD"
build_dir=$(mktemp -d "${TMPDIR:-/tmp}/MacTaskManager.XXXXXX")
trap 'rm -rf -- "$build_dir"' EXIT
app="$build_dir/任务管理器.app"
iconset="$build_dir/ResourceColumns.iconset"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" "$iconset" dist
cp Sources/Info.plist "$app/Contents/Info.plist"
version=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$app/Contents/Info.plist")
minimum=$(/usr/libexec/PlistBuddy -c 'Print :LSMinimumSystemVersion' "$app/Contents/Info.plist")
xcrun clang -fobjc-arc -O2 -Wall -Wextra -Wno-unused-parameter -Werror=unguarded-availability \
  "-mmacosx-version-min=$minimum" \
  -arch arm64 -arch x86_64 -framework AppKit Sources/*.m -o "$app/Contents/MacOS/TaskManager"
for arch in arm64 x86_64; do
  xcrun lipo "$app/Contents/MacOS/TaskManager" -verify_arch "$arch"
done
xcrun clang -fobjc-arc -framework AppKit -ISources Tools/MakeIcon.m -o "$build_dir/make-icon"
"$build_dir/make-icon" "$iconset"
python3 Tools/pack_icon.py "$iconset" "$app/Contents/Resources/ResourceColumns.icns"
codesign --force --sign - --timestamp=none "$app"
codesign --verify --strict --all-architectures "$app"
ditto --norsrc --noextattr --noacl "$app" "$root_dir/dist/任务管理器.app"
ditto -c -k --norsrc --noextattr --noacl --keepParent "$app" "$root_dir/dist/MacTaskManager-$version.zip"
print -r -- "dist/任务管理器.app" "dist/MacTaskManager-$version.zip"
