#!/bin/zsh
# Builds and signs Mouline.app, then installs it in ~/Applications (or MOULINE_INSTALL_DIR).
set -euo pipefail
cd "${0:A:h}"

nice -n 10 swift build -c release -j 3

app="$PWD/.build/bundle/Mouline.app"
[[ -e "$app" ]] && /usr/bin/trash "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$(swift build -c release --show-bin-path)/Mouline" "$app/Contents/MacOS/Mouline"
cp Resources/Info.plist "$app/Contents/Info.plist"
cp Resources/AppIcon.icns "$app/Contents/Resources/AppIcon.icns"

identity="${MOULINE_SIGN_IDENTITY:-$(security find-identity -v -p codesigning | awk -F'"' '/Developer ID Application/ { print $2; exit }')}"
codesign --force --timestamp=none --sign "${identity:--}" "$app"
codesign --verify --strict "$app"

destination="${MOULINE_INSTALL_DIR:-$HOME/Applications}"
mkdir -p "$destination"
[[ -e "$destination/Mouline.app" ]] && /usr/bin/trash "$destination/Mouline.app"
ditto "$app" "$destination/Mouline.app"
echo "Installed: $destination/Mouline.app"
if pgrep -xq Mouline; then
  echo "Quit Mouline and open it again to use the new version."
fi
