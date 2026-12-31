#!/usr/bin/env bash
set -euo pipefail

if ! command -v flutter >/dev/null 2>&1; then
  FLUTTER_DIR="/tmp/flutter"
  if [ ! -d "$FLUTTER_DIR" ]; then
    git clone https://github.com/flutter/flutter.git -b stable --depth 1 "$FLUTTER_DIR"
  fi
  export PATH="$FLUTTER_DIR/bin:$PATH"
fi

flutter --version
flutter pub get

flutter build web --release \
  --dart-define=SUPABASE_URL="${SUPABASE_URL:-https://mayxcqyitnwdggcqkskc.supabase.co}" \
  --dart-define=SUPABASE_PUBLISHABLE_KEY="${SUPABASE_PUBLISHABLE_KEY:-sb_publishable_oq4FUQEFgDd8gOEGTGV8xA_eNfb6jGM}"

if [ ! -f "build/web/index.html" ]; then
  echo "Error: build/web/index.html was not generated." >&2
  exit 1
fi

echo "Verified build/web/index.html exists."
