#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
xcrun swiftc -swift-version 5 -emit-module -emit-library -module-name FSRS -emit-module-path "$work/FSRS.swiftmodule" \
    Vendor/FSRS/Sources/FSRS/*/*.swift -o "$work/libFSRS.dylib"
xcrun swiftc -swift-version 5 -I "$work" -L "$work" -lFSRS -lsqlite3 \
    Lafzya/Course.swift Lafzya/Quiz.swift Lafzya/WordSchedule.swift Lafzya/Practice.swift Lafzya/Search.swift Lafzya/Roots.swift Lafzya/Corpus.swift Lafzya/Study.swift \
    Lafzya/Reader.swift Lafzya/Tafsir.swift Lafzya/Learning.swift Lafzya/Recitation.swift Tests/main.swift -o "$work/tests"
"$work/tests"
xcrun swiftc -swift-version 5 Lafzya/Audio.swift Tests/AudioTest.swift -o "$work/audio-test"
"$work/audio-test"
xcodebuild -project Lafzya.xcodeproj -scheme Lafzya -configuration Debug \
    -destination 'generic/platform=iOS Simulator' CODE_SIGNING_ALLOWED=NO "$@" build
