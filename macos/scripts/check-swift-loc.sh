#!/usr/bin/env bash
# Fails when the Mac shell grows past its budget. Every line counts, blank ones too.
set -euo pipefail

limit=500
cd "$(dirname "$0")/../IchorApp"

total=0
while IFS= read -r file; do
    lines=$(awk 'END { print NR }' "$file")
    printf '%5d  %s\n' "$lines" "${file#./}"
    total=$((total + lines))
done < <(find . -name '*.swift' -type f | LC_ALL=C sort)

printf '%5d  total (limit %d)\n' "$total" "$limit"
if [ "$total" -eq 0 ]; then
    echo "error: no Swift files found" >&2
    exit 1
fi
if [ "$total" -gt "$limit" ]; then
    echo "error: $((total - limit)) lines over the limit. Move the logic into Blood." >&2
    exit 1
fi
