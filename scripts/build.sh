#!/bin/zsh
set -euo pipefail
cd "${0:A:h:h}"
buildFlags=()
case "${1:-}" in
  --unsigned) buildFlags+=(CODE_SIGNING_ALLOWED=NO) ;;
  '') [[ "${TEAM_ID:-}" =~ '^[A-Z0-9]{10}$' ]] || { echo "Set TEAM_ID to your Apple team ID."; exit 2; }
      buildFlags+=("DEVELOPMENT_TEAM=$TEAM_ID") ;;
  *) exit 2 ;;
esac
xcodebuild -quiet -project AIUsage.xcodeproj -scheme AIUsage -configuration Release \
  -destination 'platform=macOS,arch=arm64' -derivedDataPath "$PWD/DerivedData" "${buildFlags[@]}" build
