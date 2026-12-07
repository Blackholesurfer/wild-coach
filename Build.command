#!/bin/bash
# Rebuilds "Wild Coach.app" from source (needs Xcode Command Line Tools). Not required if the prebuilt app runs.
set -eu
cd "$(dirname "$0")"
SRC="Sources/Model.swift Sources/Advisor.swift Sources/Follower.swift Sources/XPoster.swift Sources/CardData.swift App/main.swift"
APP="Wild Coach.app"
rm -rf "$APP"; mkdir -p "$APP/Contents/MacOS"
cp Info.plist "$APP/Contents/Info.plist"
mkdir -p "$APP/Contents/Resources"; cp Assets/bhs_logo.jpg "$APP/Contents/Resources/bhs_logo.jpg"
for arch in arm64 x86_64; do
  /usr/bin/xcrun swiftc -O -swift-version 5 -target "$arch-apple-macos12.0" $SRC -o "/tmp/WildCoach-$arch"
done
/usr/bin/lipo -create /tmp/WildCoach-arm64 /tmp/WildCoach-x86_64 -output "$APP/Contents/MacOS/WildCoach"
/usr/bin/codesign --force --sign - "$APP"
echo "Built $APP"
