#!/bin/zsh
set -euo pipefail
cd "${0:A:h:h}"
[[ "$(uname -m)" == arm64 && "$(sw_vers -productVersion | cut -d. -f1)" -ge 26 ]] ||
    { echo "Requires Apple Silicon and macOS 26 or later."; exit 1; }
[[ -n "${TEAM_ID:-}" ]] || { echo "Set TEAM_ID to your Apple development team ID."; exit 2; }
case "${1:-}" in
    '') destination="$HOME/Applications/AI Usage.app" ;;
    --check) destination="$(mktemp -d)/AI Usage.app" ;;
    *) echo "Usage: install.sh [--check]"; exit 2 ;;
esac
[[ ! -e "$destination" && ! -L "$destination" ]] ||
    { echo "Quit and move the existing AI Usage.app to a backup location before reinstalling."; exit 1; }
swift test
./scripts/build.sh
app="$PWD/DerivedData/Build/Products/Release/AI Usage.app"
codesign --verify --deep --strict "$app"
test -x "$app/Contents/PlugIns/AIUsageWidget.appex/Contents/MacOS/AIUsageWidget"
mkdir -p "${destination:h}"
ditto "$app" "$destination"
codesign --verify --deep --strict "$destination"
if [[ "${1:-}" == --check ]]; then
    echo "Verified a temporary installation at $destination"
else
    open "$destination"
fi
