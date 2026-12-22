#!/usr/bin/env bash
# Checks that an iOS/macOS .app built without the patrol CLI (so without
# PATROL_ENABLED) contains only patrol's empty PatrolPlugin: no Patrol code,
# no XCTest link, no patrol.framework and no Patrol resources.
#
# Usage: check-darwin-release-app.sh <path to .app>
set -euo pipefail

app="${1:?usage: $0 <path to .app>}"
if [ ! -d "$app" ]; then
  echo "No app at $app"
  exit 1
fi

failed=0
fail() {
  echo "::error::$*"
  failed=1
}

# Strings that only Patrol's native code (PatrolImpl, or PatrolPlugin built
# with PATROL_ENABLED) puts into a binary. ObjC class names and Swift type
# names stay in release binaries even when their symbols are stripped.
forbidden='PatrolServer|PatrolAutomator|PatrolImpl|AutomatorServer|pl\.leancode\.patrol/main|PATROL_TEST_SERVER_PORT|GCDAsyncSocket'

macho_files=()
while IFS= read -r -d '' file; do
  if file -b "$file" | grep -q 'Mach-O'; then
    macho_files+=("$file")
  fi
done < <(find "$app" -type f -print0)

if [ "${#macho_files[@]}" -eq 0 ]; then
  fail "No Mach-O files found in $app, the check didn't run"
  exit 1
fi
echo "Checking ${#macho_files[@]} Mach-O files in $app"

plugin_found=0
for file in "${macho_files[@]}"; do
  if grep -a -q 'PatrolPlugin' "$file"; then
    plugin_found=1
  fi

  matches=$(grep -a -o -E "$forbidden" "$file" | sort -u || true)
  if [ -n "$matches" ]; then
    fail "$file contains Patrol code: $(echo "$matches" | tr '\n' ' ')"
  fi

  if otool -L "$file" | tail -n +2 | grep -q 'XCTest'; then
    fail "$file links XCTest: $(otool -L "$file" | grep XCTest | xargs)"
  fi
done

# The plugin registrant references PatrolPlugin, so if it's missing, patrol
# wasn't built into the app and the checks above prove nothing.
if [ "$plugin_found" -eq 0 ]; then
  fail "No binary in $app contains PatrolPlugin, so patrol isn't in the app"
fi

while IFS= read -r -d '' framework; do
  fail "$app embeds $framework"
done < <(find "$app" -type d -iname 'patrol*.framework' -print0)

# Resource bundles of patrol (patrol_resources.bundle with CocoaPods) may only
# contain an Info.plist (and a code signature).
while IFS= read -r -d '' bundle; do
  contents=$(find "$bundle" -type f ! -name 'Info.plist' ! -path '*/_CodeSignature/*')
  if [ -n "$contents" ]; then
    fail "$bundle isn't empty:"
    echo "$contents"
  fi
done < <(find "$app" -type d -iname 'patrol*.bundle' -print0)

if [ "$failed" -eq 0 ]; then
  echo "OK: $app contains only the empty PatrolPlugin"
fi
exit "$failed"
