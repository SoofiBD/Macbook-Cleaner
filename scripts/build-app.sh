#!/bin/bash
# Builds "dist/Clean Mac.app" with the command line tool inside it.
# Signs with $SIGN_IDENTITY when set, otherwise ad hoc (enough for the Mac that built it).
set -euo pipefail
cd "$(dirname "$0")/.."

version=$(sed -n 's/^public let cleanMacVersion = "\(.*\)"$/\1/p' Sources/CleanCore/Model.swift)
[ -n "$version" ] || { echo "version not found in Model.swift" >&2; exit 1; }

swift build -c release "$@"
built=$(swift build -c release "$@" --show-bin-path)

# Assemble and sign outside the checkout: a synced folder such as Desktop adds file attributes that codesign rejects.
stage=$(mktemp -d)
trap 'rm -rf "$stage"' EXIT
app="$stage/Clean Mac.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Helpers" "$app/Contents/Resources"
cp "$built/CleanMacApp" "$app/Contents/MacOS/Clean Mac"
cp "$built/cleanmac" "$app/Contents/Helpers/cleanmac"
cp -R Resources/en.lproj Resources/tr.lproj Resources/AppIcon.icns "$app/Contents/Resources/"
cp Resources/Info.plist "$app/Contents/Info.plist"
plutil -replace CFBundleShortVersionString -string "$version" "$app/Contents/Info.plist"
plutil -replace CFBundleVersion -string "$version" "$app/Contents/Info.plist"

identity=${SIGN_IDENTITY:--}
options=()
[ "$identity" = "-" ] || options=(--options runtime --timestamp)
codesign --force ${options[@]+"${options[@]}"} --sign "$identity" "$app/Contents/Helpers/cleanmac"
codesign --force ${options[@]+"${options[@]}"} --sign "$identity" "$app"
codesign --verify --strict "$app"

rm -rf "dist/Clean Mac.app"
mkdir -p dist
ditto "$app" "dist/Clean Mac.app"
echo "dist/Clean Mac.app $version"
