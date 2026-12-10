#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
# Build script to print the wPRangler Concept Paper HTML to US Letter PDF via headless Chrome.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
INPUT_HTML="${1:-$SCRIPT_DIR/wPRangler-Concept-Paper.html}"
OUTPUT_PDF="${2:-$SCRIPT_DIR/../wPRangler-Concept-Paper.pdf}"

CHROME="/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"
if [[ ! -x "$CHROME" ]]; then
  echo "Error: Google Chrome not found at $CHROME" >&2
  exit 1
fi

ABS_INPUT="$(cd "$(dirname "$INPUT_HTML")" && pwd)/$(basename "$INPUT_HTML")"
mkdir -p "$(dirname "$OUTPUT_PDF")"
ABS_OUTPUT="$(cd "$(dirname "$OUTPUT_PDF")" && pwd)/$(basename "$OUTPUT_PDF")"

PROFILE_DIR="$(mktemp -d /tmp/wprangler-chrome.XXXXXX)"
trap 'rm -rf "$PROFILE_DIR"' EXIT

"$CHROME" \
  --headless=new \
  --disable-gpu \
  --no-sandbox \
  --user-data-dir="$PROFILE_DIR" \
  --no-pdf-header-footer \
  --print-to-pdf-no-header \
  --print-to-pdf="$ABS_OUTPUT" \
  "file://$ABS_INPUT"

echo "Built PDF: $ABS_OUTPUT"
