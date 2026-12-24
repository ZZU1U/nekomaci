#!/usr/bin/env bash
set -euo pipefail
cd -P "$(dirname "${BASH_SOURCE[0]}")/.."

if [[ $(uname -s) != Darwin ]]; then
  echo 'The standalone prototype builds on macOS only.' >&2
  exit 1
fi
if ! xcode-select -p >/dev/null 2>&1 || ! xcrun --find swiftc >/dev/null 2>&1; then
  echo 'Apple Command Line Tools are needed (xcode-select --install). Full Xcode is not required.' >&2
  exit 1
fi
if ! command -v node >/dev/null; then
  echo 'Node.js 20+ is needed to prepare the existing artwork. No npm install is needed.' >&2
  exit 1
fi

output="$PWD/.native-build"
app="$output/Nekomaci.app"
for path in "$output" "$app"; do
  if [[ -L $path ]]; then
    echo "Refusing to build into a linked directory: $path" >&2
    exit 1
  fi
done
mkdir -p "$output"
scratch=$(mktemp -d "$output/build.XXXXXX")
staged="$scratch/Nekomaci.app"
previous="$scratch/previous.app"
cleanup() {
  if [[ ! -e "$app" && ! -L "$app" && -d "$previous" ]]; then
    # Restore the prior working build if installation of the new one failed.
    [[ $(cd -P "$previous" && pwd) == "$previous" ]] && mv "$previous" "$app" || return
  fi
  if [[ "$scratch" == "$output"/build.* && ! -L "$scratch" && $(cd -P "$scratch" && pwd) == "$scratch" ]]; then
    rm -r -- "$scratch"
  fi
}
trap cleanup EXIT
mkdir -p "$staged/Contents/MacOS" "$staged/Contents/Resources" "$scratch/modules"
node native/prepare-assets.mjs "$staged/Contents/Resources"
cp native/Info.plist "$staged/Contents/Info.plist"
cp LICENSE NOTICE "$staged/Contents/Resources/"
xcrun --sdk macosx swiftc -parse-as-library -Osize -target "$(uname -m)-apple-macos14.0" \
  -sdk "$(xcrun --sdk macosx --show-sdk-path)" -module-cache-path "$scratch/modules" \
  native/ClockFace.swift native/Scene.swift native/Settings.swift native/DeskMetrics.swift \
  native/TimerGirl.swift native/MenuCalendar.swift native/SavedCasts.swift \
  native/DesktopPlacement.swift native/ArrangeSession.swift native/ArrangeUI.swift native/LoginItem.swift \
  native/SmokeTest.swift native/main.swift -o "$staged/Contents/MacOS/Nekomaci"
codesign --force --sign - "$staged"
codesign --verify --strict "$staged"
if [[ -e "$app" ]]; then
  if [[ ! -d "$app" || $(cd -P "$app" && pwd) != "$app" ]]; then
    echo "Refusing to replace unexpected build output: $app" >&2
    exit 1
  fi
  if [[ $(plutil -extract CFBundleIdentifier raw "$app/Contents/Info.plist" 2>/dev/null) != local.nekomaci.desktop-prototype ]]; then
    echo "Refusing to replace a different application: $app" >&2
    exit 1
  fi
  mv "$app" "$previous"
fi
[[ $(cd -P "$staged" && pwd) == "$staged" ]]
mv "$staged" "$app"
printf 'Built %s\nTry it: open .native-build/Nekomaci.app\n' "$app"
