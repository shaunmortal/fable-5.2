#!/bin/zsh
# Builds Jarvis.app next to this folder's Package.swift.
# Signed with the certificate from signing-setup.sh when there is one, so macOS keeps the permissions it gave. Without it the
# signature is ad hoc, macOS ties permissions to the exact build, and after a rebuild they have to be given again.
set -e
cd "$(dirname "$0")/.."
swift build -c release --product Jarvis
app=Jarvis.app
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
# `install` puts a new file in place of the old one, so a Jarvis that is still running keeps its own.
install -m 755 "$(swift build -c release --show-bin-path)/Jarvis" "$app/Contents/MacOS/Jarvis"
install -m 644 App/Info.plist "$app/Contents/Info.plist"
install -m 644 App/Jarvis.icns "$app/Contents/Resources/Jarvis.icns"
# The hardened runtime keeps other programs from loading code into Jarvis and using its permissions.
keychain=$HOME/.config/jarvis/signing.keychain-db
if [ -f $keychain ]; then
  security unlock-keychain -p "$(<$HOME/.config/jarvis/signing.pass)" $keychain
  identity=(--keychain $keychain --sign "Jarvis Local")
else
  identity=(--sign -)
fi
codesign --force $identity --options runtime --entitlements App/Jarvis.entitlements "$app"
codesign --verify --strict "$app"
echo "Built $(pwd)/$app"
