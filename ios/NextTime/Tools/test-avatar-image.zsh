#!/bin/zsh
set -eu
cd -- "${0:A:h}/../../.."
SIM="${1:?Pass a booted Simulator UDID}"
folder=$(mktemp -d "${TMPDIR:-/tmp}/nexttime-avatar-tests.XXXXXXXX")
trap 'rm -rf -- "$folder"' EXIT
sdk=$(xcrun --sdk iphonesimulator --show-sdk-path)
xcrun swiftc -parse-as-library -sdk "$sdk" -target arm64-apple-ios18.0-simulator \
    ios/NextTime/App/AvatarImage.swift ios/NextTime/Tools/AvatarImageSmoke.swift -o "$folder/smoke"
xcrun simctl spawn "$SIM" "$folder/smoke" "$PWD/ios/NextTime/App/Fonts/NextTimeTitleSerif.ttf"
