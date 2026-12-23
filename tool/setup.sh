#!/usr/bin/env bash
# Prepares a fresh clone: dependencies + generated code. Safe to run again.
set -euo pipefail
cd "$(dirname "$0")/.."

command -v flutter >/dev/null || { echo "Flutter is not in your PATH: https://docs.flutter.dev/get-started"; exit 1; }

if [ ! -f lib/.env ]; then
  cp lib/.env.example lib/.env
  echo "Created lib/.env from the example: add your API keys to it, then run this script again."
fi

flutter pub get
dart run build_runner build --delete-conflicting-outputs

echo
echo "Ready. Run on a device:  flutter run"
echo "Build the APKs:          flutter build apk --split-per-abi --release"
