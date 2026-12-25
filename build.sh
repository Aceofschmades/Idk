#!/bin/sh
set -e
rm -rf build ChatBox.ipa
mkdir -p build/Payload/ChatBox.app
xcrun -sdk iphoneos swiftc -target arm64-apple-ios17.0 -parse-as-library -O App.swift -o build/Payload/ChatBox.app/ChatBox
cp Info.plist build/Payload/ChatBox.app/
(cd build && zip -qr ../ChatBox.ipa Payload)
