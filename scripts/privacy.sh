#!/bin/zsh
set -eu
if git ls-files | grep -Ei '(^|/)(LocalSigning.xcconfig|xcuserdata|DerivedData|\.build|\.env|\.DS_Store)|\.(p12|pem|key|provisionprofile|mobileprovision|log|zip|app)$'; then
  echo 'Unexpected local file'
  exit 1
fi
if git grep -IlE '(/Us[e]rs/[^/]+/|DEVELOPMENT_TEAM[ ]*=[ ]*[A-Z0-9]{10}|[[:alnum:]_.+-]+@[[:alnum:]-]+\.[a-zA-Z]{2,}|BEGIN [A-Z ]*PRIVATE KEY)' -- ':!scripts/privacy.sh'; then
  echo 'Review potential identity or signing data'
  exit 1
fi
