#!/bin/zsh
# Builds Jarvis.app: the core in core/ with the Rust compiler, the rest in Sources/ with Apple's. No packages.
set -e
cd "${0:A:h}"
app=build/Jarvis.app
rm -rf "$app"
mkdir -p "$app/Contents/MacOS"
cp Info.plist "$app/Contents/Info.plist"
core/build.sh build/kestrel_core.a
swiftc -O -swift-version 5 -target "$(uname -m)-apple-macos14.0" -import-objc-header core/kestrel.h Sources/*.swift build/kestrel_core.a \
  -Xlinker -dead_strip -o "$app/Contents/MacOS/Jarvis"
# A code signing certificate of your own keeps macOS permissions valid after a rebuild: JARVIS_SIGNING="its name" ./build.sh
# Without one the app still works, but every new build needs the permissions again.
name="${JARVIS_SIGNING:-Kestrel Local Signing}"
security find-certificate -c "$name" >/dev/null 2>&1 || { name=-; echo "No signing certificate found, so macOS will ask for the permissions again after each build." }
codesign --force --sign "$name" "$app"
echo "Built $PWD/$app"
