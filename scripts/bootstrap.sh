#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
command -v flutter >/dev/null || { echo 'Flutter SDK required (3.29.1 or newer).'; exit 1; }
# Generate standard native runners without overwriting authored source.
if [[ ! -d android || ! -d ios ]]; then
  tmp="$(mktemp -d)"
  trap 'rm -rf "$tmp"' EXIT
  flutter create --org com.example --project-name field_visit --platforms android,ios "$tmp/field_visit"
  for item in android ios .metadata; do
    if [[ ! -e "$item" ]]; then cp -R "$tmp/field_visit/$item" "$item"; fi
  done
fi
python3 - <<'PY'
import plistlib
from pathlib import Path
path = Path('ios/Runner/Info.plist')
with path.open('rb') as f:
    plist = plistlib.load(f)
plist['NSCameraUsageDescription'] = 'Capture a shop photo for your visit.'
plist['NSPhotoLibraryUsageDescription'] = 'Attach an existing shop photo to your visit.'
plist['CFBundleDisplayName'] = 'Field Visit'
with path.open('wb') as f:
    plistlib.dump(plist, f, sort_keys=False)
PY
flutter pub get
dart format lib test
if [[ "${1:-}" == "--run" ]]; then flutter run; fi
