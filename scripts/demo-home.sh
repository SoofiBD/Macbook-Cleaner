#!/bin/bash
# Fills a folder with a realistic home so you can try the app without touching your own files:
#   scripts/demo-home.sh /tmp/demo && CLEANMAC_HOME=/tmp/demo "dist/Clean Mac.app/Contents/MacOS/Clean Mac"
# Big files are APFS clones of one another, so 60 GB of demo data takes about 1 GB of disk.
set -euo pipefail

home=${1:?usage: demo-home.sh <empty folder>}
[ -z "$(ls -A "$home" 2>/dev/null)" ] || { echo "$home is not empty" >&2; exit 1; }
mkdir -p "$home"
home=$(cd "$home" && pwd -P)
seed=$home/.seed
mkfile 1g "$seed"

# put <path> <whole GB> [days old]
put() {
  mkdir -p "$home/$1"
  local i
  for ((i = 0; i < $2; i++)); do cp -c "$seed" "$home/$1/part$i"; done
  find "$home/$1" -exec touch -t "$(date -v-"${3:-40}"d +%Y%m%d%H%M)" {} +
}

put "Library/Caches/com.spotify.client" 4
put "Library/Caches/com.figma.Desktop" 1 3
put "Library/Caches/Google/Chrome" 2 1
put "Library/Application Support/Slack/Cache" 2 5
put "Library/Developer/Xcode/DerivedData/Weather-abcdefgh" 6 90
put "Library/Developer/Xcode/DerivedData/Notes-ijklmnop" 3 2
put "Library/Logs/DiagnosticReports" 1
put ".npm/_cacache" 3 20
put ".gradle/caches" 4 120
put ".cache/huggingface/hub" 7 60
put "Library/Caches/Homebrew" 2 30
put "Library/Developer/Xcode/iOS DeviceSupport/iPhone18,1 26.0" 5 200
put "Projects/portfolio/node_modules" 1 300
put "Projects/shop/node_modules" 2 1
echo '{}' | tee "$home/Projects/portfolio/package.json" > "$home/Projects/shop/package.json"
put "Library/MobileSync/Backup/00008110" 9 400
put "Library/Developer/CoreSimulator/Devices" 3
put "Library/Application Support/com.oldtool.editor" 1 700
mkdir -p "$home/Downloads" "$home/Movies"
cp -c "$seed" "$home/Downloads/Installer.dmg"
cp -c "$seed" "$home/Movies/Holiday 2024.mov"
for app in Editor:com.maker.editor:2 Player:com.media.player:1; do
  IFS=: read -r name id size <<< "$app"
  put "Applications/$name.app/Contents/Resources" "$size" 100
  plutil -create xml1 "$home/Applications/$name.app/Contents/Info.plist"
  plutil -insert CFBundleIdentifier -string "$id" "$home/Applications/$name.app/Contents/Info.plist"
  put "Library/Application Support/$name" 1 100
done
rm "$seed"
echo "Demo home ready: $home"
