#!/bin/bash
# Builds bin/AutoCat.app. Needs Apple's Command Line Tools and the .NET SDK (for its C# compiler).
# usage: macos/build.sh [path to BongoCat.app]     DOTNET=/path/to/dotnet if it is not on PATH
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
root="$(cd "$here/.." && pwd)"
out="$root/bin"
game="${1:-$HOME/Library/Application Support/Steam/steamapps/common/BongoCat/BongoCat.app}"
[ -d "$game/Contents/Resources/Data/Managed" ] || {
  echo "Bongo Cat not found; pass the path to BongoCat.app" >&2
  exit 1
}
version="$(sed -nE 's/.*AssemblyVersion\("([0-9]+\.[0-9]+\.[0-9]+).*/\1/p' "$root/src/AssemblyInfo.cs" | head -1)"
id="${version//./}"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
app="$work/AutoCat.app"
resources="$app/Contents/Resources"
mkdir -p "$app/Contents/MacOS" "$resources" "$out"

pids=()
"$here/build-bridge.sh" "$game" "$work/autocat.runtime.$id.dll" & pids+=($!)
clang -arch arm64 -arch x86_64 -mmacosx-version-min=13.0 -O2 -Wall -Wextra -dynamiclib \
  -install_name @rpath/autocat-loader.dylib "$here/native/loader.c" -o "$resources/autocat-loader.dylib" & pids+=($!)
clang -arch arm64 -arch x86_64 -mmacosx-version-min=13.0 -O2 -Wall -Wextra \
  "$here/native/attach.c" -o "$resources/autocat-attach" & pids+=($!)
read -ra archs <<< "${ARCHS:-arm64 x86_64}"  # ARCHS=arm64 gives a quick local build
for arch in "${archs[@]}"; do
  swiftc -O -swift-version 5 -target "$arch-apple-macosx13.0" -module-name AutoCat \
    "$here"/app/*.swift -o "$work/AutoCat-$arch" & pids+=($!)
done
(
  swiftc "$here/icon.swift" -o "$work/icon"
  "$work/icon" "$root/assets/autocat.png" "$work/icon.iconset"
  iconutil -c icns "$work/icon.iconset" -o "$resources/AutoCat.icns"
) & pids+=($!)
for pid in "${pids[@]}"; do wait "$pid"; done

lipo -create "${archs[@]/#/$work/AutoCat-}" -output "$app/Contents/MacOS/AutoCat"
cp "$work/autocat.runtime.$id.dll" "$resources/autocat.runtime.dll"
cat > "$app/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>AutoCat</string>
<key>CFBundleIdentifier</key><string>com.kaankutluturk.autocat</string>
<key>CFBundleName</key><string>AutoCat</string>
<key>CFBundleIconFile</key><string>AutoCat</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>$version</string>
<key>CFBundleVersion</key><string>$id</string>
<key>LSMinimumSystemVersion</key><string>13.0</string>
<key>LSApplicationCategoryType</key><string>public.app-category.utilities</string>
<key>NSHighResolutionCapable</key><true/>
</dict></plist>
PLIST
codesign --force -s - "$resources/autocat-loader.dylib"
codesign --force -s - "$resources/autocat-attach"
codesign --force -s - "$app"
"$app/Contents/MacOS/AutoCat" --self-test
"$here/check-game.sh" "$game" "$resources/autocat.runtime.dll" | grep -v '^PASS'
rm -rf "$out/AutoCat.app"
cp -R "$app" "$out/AutoCat.app"
ditto -c -k --norsrc --noextattr --keepParent "$out/AutoCat.app" "$out/autocat-mac.zip"
echo "built $out/AutoCat.app and $out/autocat-mac.zip"
