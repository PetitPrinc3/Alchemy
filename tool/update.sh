#!/usr/bin/env bash
# When YouTube changes and something stops working: takes the latest versions of
# the two libraries that follow it, and builds the app with them.
#
#   tool/update.sh            build only
#   tool/update.sh --install  then install it on the connected phone
#
# If a new version does not fit, the previous one comes back.
set -uo pipefail
cd "$(dirname "$0")/.."

PROPERTIES=android/gradle.properties
APKS=build/app/outputs/flutter-apk
INSTALL=false
[ "${1:-}" = "--install" ] && INSTALL=true

command -v flutter >/dev/null || { echo "Flutter is not in your PATH: https://docs.flutter.dev/get-started"; exit 1; }

current() { sed -n "s/^$1=//p" "$PROPERTIES" | tr -d '\r'; }
latest() {
  git ls-remote --tags --refs "$1" | sed 's#.*refs/tags/##' \
    | grep -E '^v?[0-9]+\.[0-9]+\.[0-9]+$' | sed 's/^v//' | sort -t. -k1,1n -k2,2n -k3,3n | tail -1 | sed 's/^/v/'
}
use() {
  sed -i.bak -e "s/^newPipeExtractorVersion=.*/newPipeExtractorVersion=$1/" \
    -e "s/^innerTubeXVersion=.*/innerTubeXVersion=$2/" "$PROPERTIES" && rm -f "$PROPERTIES.bak"
}
build() {
  local keys=()
  [ -f lib/.env ] && keys=(--dart-define-from-file=lib/.env)
  flutter build apk --release --split-per-abi ${keys[@]+"${keys[@]}"}
}

OLD_AUDIO=$(current newPipeExtractorVersion)
OLD_PAGES=$(current innerTubeXVersion)
NEW_AUDIO=$(latest https://github.com/TeamNewPipe/NewPipeExtractor.git)
NEW_PAGES=$(latest https://github.com/MetrolistGroup/innertubex.git)
if [ -z "$NEW_AUDIO" ] || [ -z "$NEW_PAGES" ]; then
  echo "GitHub does not answer: try again later. Nothing was changed."
  exit 1
fi

echo "NewPipe Extractor (audio):  $OLD_AUDIO -> $NEW_AUDIO"
echo "InnerTubeX (search, pages): $OLD_PAGES -> $NEW_PAGES"

# Both at once, then one at a time: one of them is better than nothing
TRIES=("$NEW_AUDIO $NEW_PAGES")
if [ "$OLD_AUDIO $OLD_PAGES" = "$NEW_AUDIO $NEW_PAGES" ]; then
  echo "Both are already the latest: building with them."
elif [ "$OLD_AUDIO" != "$NEW_AUDIO" ] && [ "$OLD_PAGES" != "$NEW_PAGES" ]; then
  TRIES+=("$NEW_AUDIO $OLD_PAGES" "$OLD_AUDIO $NEW_PAGES")
fi

DONE=""
for versions in "${TRIES[@]}"; do
  read -r audio pages <<<"$versions"
  echo
  echo "== Building with NewPipe Extractor $audio and InnerTubeX $pages"
  use "$audio" "$pages"
  if build; then DONE=$versions; break; fi
done

echo
if [ -z "$DONE" ]; then
  use "$OLD_AUDIO" "$OLD_PAGES"
  echo "The build failed: $OLD_AUDIO and $OLD_PAGES are back in $PROPERTIES."
  echo "The code of the app has to be adapted: the first error above says where."
  exit 1
fi

echo "Done: the APKs are in $APKS (app-arm64-v8a-release.apk for almost every phone)."
if $INSTALL; then
  ADB=$(command -v adb || echo "${ANDROID_HOME:-$HOME/Android/Sdk}/platform-tools/adb")
  "$ADB" install -r "$APKS/app-arm64-v8a-release.apk" || exit 1
fi
