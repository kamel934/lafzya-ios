#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
xcrun swiftc -swift-version 5 -emit-module -emit-library -module-name FSRS -emit-module-path "$work/FSRS.swiftmodule" \
    Vendor/FSRS/Sources/FSRS/*/*.swift -o "$work/libFSRS.dylib"
xcrun swiftc -swift-version 5 -I "$work" -L "$work" -lFSRS -lsqlite3 \
    Bayan/Course.swift Bayan/Quiz.swift Bayan/WordSchedule.swift Bayan/Practice.swift Bayan/Search.swift Bayan/Corpus.swift Bayan/Study.swift \
    Bayan/Reader.swift Bayan/Tafsir.swift Bayan/Learning.swift Bayan/Recitation.swift Tests/main.swift -o "$work/tests"
"$work/tests"
xcrun swiftc -swift-version 5 Bayan/Audio.swift Tests/AudioTest.swift -o "$work/audio-test"
"$work/audio-test"
xcodebuild -project Bayan.xcodeproj -scheme Bayan -configuration Debug \
    -destination 'generic/platform=iOS Simulator' CODE_SIGNING_ALLOWED=NO "$@" build
