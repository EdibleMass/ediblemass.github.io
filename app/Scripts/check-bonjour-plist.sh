#!/usr/bin/env bash
# iOS browses only the Bonjour service types declared in Info.plist. A type
# present in the Swift list but missing from the plist fails silently at
# runtime and looks exactly like a network with nothing on it — so the two
# lists are checked mechanically rather than by eye.
#
# Runs anywhere: plain text comparison, no Xcode, no plutil.
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
swift_source="$root/SweepCore/Sources/SweepCore/CameraFingerprint.swift"
plist="$root/HiddenCameraSweep/Resources/Info.plist"

for file in "$swift_source" "$plist"; do
  [ -f "$file" ] || { echo "missing: $file" >&2; exit 2; }
done

# The Swift array literal, from `bonjourServiceTypes` up to its closing bracket.
swift_types="$(
  sed -n '/bonjourServiceTypes: \[String\] = \[/,/^    \]/p' "$swift_source" \
    | grep -oE '_[A-Za-z0-9-]+\._(tcp|udp)' | sort -u
)"

# The plist array, from the NSBonjourServices key to its closing tag.
plist_types="$(
  sed -n '/<key>NSBonjourServices<\/key>/,/<\/array>/p' "$plist" \
    | grep -oE '_[A-Za-z0-9-]+\._(tcp|udp)' | sort -u
)"

if [ -z "$swift_types" ] || [ -z "$plist_types" ]; then
  echo "FAIL: could not extract a service list from one of the files" >&2
  exit 1
fi

missing_in_plist="$(comm -23 <(echo "$swift_types") <(echo "$plist_types"))"
missing_in_swift="$(comm -13 <(echo "$swift_types") <(echo "$plist_types"))"

status=0
if [ -n "$missing_in_plist" ]; then
  echo "FAIL: declared in Swift but not in Info.plist (these will never resolve):" >&2
  echo "$missing_in_plist" | sed 's/^/  /' >&2
  status=1
fi
if [ -n "$missing_in_swift" ]; then
  echo "FAIL: declared in Info.plist but unused in Swift (drop them):" >&2
  echo "$missing_in_swift" | sed 's/^/  /' >&2
  status=1
fi

if [ "$status" -eq 0 ]; then
  echo "OK: $(echo "$swift_types" | wc -l | tr -d ' ') Bonjour service types agree."
fi
exit "$status"
