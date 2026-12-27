#!/bin/zsh
set -euo pipefail
cd "$(dirname "$0")"
tmp="$(mktemp -d "${TMPDIR:-/tmp}/TuckTests.XXXXXXXX")"
trap 'rm -f "$tmp/tests"; rmdir "$tmp"' EXIT
if [[ "${1:-}" == "--ui" ]]; then
    swiftc -swift-version 6 -strict-concurrency=complete -parse-as-library -target arm64-apple-macosx27.0 \
        Sources/{BarLayout,GlassBand,IconStrip,IconStyle,MenuAccess,MenuGeometry,MenuGlyph,MenuSwitches,Plan,Preferences}.swift Tests/StripAppKit.swift -o "$tmp/tests"
    "$tmp/tests"
    exit 0
fi
swiftc -swift-version 6 -strict-concurrency=complete -parse-as-library Sources/{BarLayout,FocusIcon,MenuAccess,MenuGeometry,MenuOrder,MenuSwitches,Plan,Preferences}.swift Tests/main.swift -o "$tmp/tests"
"$tmp/tests"
if grep -En 'SettingsDriver|systempreferences|MBAssessment|CMIO|CGEventPost|repeats:[[:space:]]*true' Sources/*.swift; then exit 1; fi
echo "No settings automation, repeating timers or camera hooks."
