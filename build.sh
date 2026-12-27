#!/bin/zsh
# Build and verify locally. Optional measurements run only on demand.
set -euo pipefail
umask 077
cd "$(dirname "$0")"
app="$HOME/Applications/Tuck.app"
pending="$HOME/Applications/.Tuck-update"
previous="$pending/previous"
mode="${1:-install}"
fail() { print -u2 -- "$1"; exit 1; }
(( $# <= 1 )) || fail 'Expected at most one action.'
[[ ! -L "$HOME/Applications" && ! -L "$app" && ! -L "$app/Contents" ]] || fail 'Unexpected install path.'

verify_bundle() {
  local bundle="$1"
  [[ -d "$bundle" && ! -L "$bundle" && ! -L "$bundle/Contents" ]] || return 1
  [[ "$(plutil -extract CFBundleIdentifier raw "$bundle/Contents/Info.plist")" == com.champ.tuck ]] || return 1
  codesign --verify --strict -R='identifier "com.champ.tuck"' "$bundle" || return 1
  codesign -dvv "$bundle" 2>&1 | grep -E 'CodeDirectory .*flags=.*runtime' >/dev/null
}

release_id() {
  local id
  id=$(codesign -dvvv "$1" 2>&1 | awk -F= '/^CDHash=/{ print $2 }') || return 1
  [[ -n "$id" && "$id" != *[^0-9a-f]* ]] || return 1
  print -r -- "$id"
}

require_quit() {
  local rc=0
  pgrep -u "$EUID" -x Tuck >/dev/null || rc=$?
  (( rc == 1 )) || fail 'Quit Tuck normally before installing or rolling back. Check process access if it is already closed.'
}

measure_running() {
  local pid executable
  pid=$(pgrep -u "$EUID" -x Tuck) || fail 'Start the installed Tuck before measuring.'
  [[ "$pid" == <-> ]] || fail 'Expected a single running copy of Tuck.'
  executable="$app/Contents/MacOS/Tuck"
  [[ "$(ps -p "$pid" -o command=)" == "$executable" ]] || fail 'Expected a normal launch of the installed Tuck.'
  du -sk "$app"
  top -l 2 -s 5 -pid "$pid" -stats pid,command,cpu,mem,time,idlew | awk -v p="$pid" '
    $1 == p && $2 == "Tuck" {
      # top marks a rising counter with a trailing plus, e.g. 389+.
      wakes = $6
      sub(/[+]$/, "", wakes)
      if (!n++) base = wakes
      cpu = $3; mem = $4
    }
    END {
      if (n != 2 || base !~ /^[0-9]+$/ || wakes !~ /^[0-9]+$/ || (wakes + 0) < (base + 0)) exit 1
      printf "5-second sample  CPU %s%%, memory %s, idle wakeups %d\n", cpu, mem, wakes - base
    }' || fail 'Incomplete resource sample. Existing recovery files were kept.'
  [[ "$(ps -p "$pid" -o command=)" == "$executable" ]] || fail 'Tuck changed while sampling.'
}

require_pending() {
  [[ -d "$pending" && -O "$pending" && ! -L "$pending" &&
     -f "$pending/candidate" && ! -L "$pending/candidate" ]] || fail 'No verified update is pending.'
  verify_bundle "$previous" || fail 'Recovery copy failed verification. Keeping it for inspection.'
  if [[ -e "$app/Contents" ]]; then
    local current
    current=$(release_id "$app") || fail 'Cannot identify the current build. Recovery files were kept.'
    [[ "$current" == "$(<"$pending/candidate")" ]] || fail 'The app changed after installation. Recovery files were kept.'
  elif [[ "$mode" != --rollback ]]; then
    fail 'The app was removed. Recovery files were kept.'
  fi
}

case "$mode" in
  --measure)
    verify_bundle "$app" || fail 'Tuck failed signature or runtime verification.'
    measure_running
    exit 0 ;;
  --finish)
    # Called by the updater only after real menu bar tests have passed.
    verify_bundle "$app" || fail 'Tuck failed signature or runtime verification.'
    require_pending
    measure_running
    verify_bundle "$app" || fail 'App changed during sampling. Recovery copy kept.'
    require_pending
    rm -rf -- "$previous/Contents"
    rmdir "$previous"
    rm "$pending/candidate"
    rmdir "$pending"
    echo 'Verified the installed build and removed its temporary recovery copy.'
    exit 0 ;;
  --rollback)
    require_quit
    require_pending
    [[ ! -e "$pending/rejected" && ! -L "$pending/rejected" ]] || fail 'An interrupted restore needs inspection.'
    if [[ -d "$app/Contents" ]]; then mv "$app/Contents" "$pending/rejected"; fi
    mv "$previous/Contents" "$app/Contents"
    verify_bundle "$app" || fail 'Restore check failed. Kept the recovery directory.'
    rm -rf -- "$pending/rejected"
    rmdir "$previous"
    rm "$pending/candidate"
    rmdir "$pending"
    echo 'Restored the previous Tuck build.'
    exit 0 ;;
  --check | --package) ;;
  install)
    [[ ! -e "$pending" && ! -L "$pending" ]] || fail 'Complete the pending verification or restore the previous build first.'
    require_quit ;;
  *) fail 'Use build.sh [--check | --package | --measure | --finish | --rollback].' ;;
esac

zsh test.sh
tmp="$(mktemp -d "${TMPDIR:-/tmp}/TuckBuild.XXXXXXXX")"
trap 'rm -rf -- "$tmp"' EXIT
release="$tmp/release"
mkdir -p "$release/Contents/MacOS" "$release/Contents/Resources"
swiftc -Osize -swift-version 6 -strict-concurrency=complete -whole-module-optimization -target arm64-apple-macosx27.0 \
  -Xlinker -dead_strip -Xlinker -x \
  -framework Cocoa -framework SwiftUI -framework ServiceManagement \
  -o "$release/Contents/MacOS/Tuck" \
  Sources/{AppDelegate,BarLayout,BarReader,ChooserWindow,FocusIcon,GlassBand,IconStrip,IconStyle,MenuAccess,MenuGeometry,MenuGlyph,MenuOrder,MenuSwitches,Plan,Preferences,TuckController,TuckMain}.swift

cp -X Info.plist "$release/Contents/"
cp -X Resources/AppIcon.icns "$release/Contents/Resources/"
printf 'APPL????' > "$release/Contents/PkgInfo"
codesign --force --options runtime --sign - --identifier com.champ.tuck \
  --requirements '=designated => identifier "com.champ.tuck"' "$release"
verify_bundle "$release" || fail 'Candidate failed signature or runtime verification.'
echo 'Candidate and installed sizes in KiB'
du -sk "$release"
if [[ -d "$app" ]]; then du -sk "$app"; fi
if [[ "$mode" == --check ]]; then
  echo 'Verified Tuck without installing.'
  exit 0
fi

if [[ "$mode" == --package ]]; then
  # Build distribution archives from the verified candidate only. Never copy
  # from Applications, the user's preferences, or the working directory.
  version=$(plutil -extract CFBundleShortVersionString raw "$release/Contents/Info.plist")
  [[ "$version" == <->.<->.<-> ]] || fail 'Expected a three-part release version.'
  name="Tuck-$version"
  [[ ! -L dist ]] || fail 'Unexpected distribution path.'
  mkdir -p dist
  out="$PWD/dist/$name"
  [[ ! -e "$out" && ! -L "$out" ]] || fail "Already exists: $out"
  stage="$tmp/stage"
  archives="$tmp/archives"
  mkdir "$stage" "$archives"
  mv "$release" "$stage/Tuck.app"
  cp -X LICENSE "$stage/LICENSE.txt"
  find "$stage" -type d -exec chmod 755 {} +
  find "$stage" -type f -exec chmod 644 {} +
  chmod 755 "$stage/Tuck.app/Contents/MacOS/Tuck"
  verify_bundle "$stage/Tuck.app" || fail 'Staged app failed verification.'
  (cd "$stage" && /usr/bin/zip -q -X -r "$archives/$name.zip" Tuck.app LICENSE.txt)
  ln -s /Applications "$stage/Applications"
  /usr/sbin/diskutil image create from --format UDZO --volumeName "Tuck $version" "$stage" "$archives/$name.dmg"
  (cd "$archives" && shasum -a 256 "$name.dmg" "$name.zip" > SHA256SUMS.txt && shasum -a 256 -c SHA256SUMS.txt)
  mkdir "$out"
  mv "$archives/$name.dmg" "$archives/$name.zip" "$archives/SHA256SUMS.txt" "$out/"
  echo "Packaged $out without installing."
  exit 0
fi

require_quit
mkdir -p "$app"
candidate=$(release_id "$release")
if [[ -d "$app/Contents" ]]; then
  verify_bundle "$app" || fail 'The existing Tuck build could not be verified. It was left untouched.'
  mkdir -m 700 "$pending"
  mkdir "$previous"
  print -r -- "$candidate" > "$pending/candidate"
  mv "$app/Contents" "$previous/Contents"
fi
if ! mv "$release/Contents" "$app/Contents" || ! verify_bundle "$app" || [[ "$(release_id "$app")" != "$candidate" ]]; then
  if [[ -d "$app/Contents" ]]; then mv "$app/Contents" "$tmp/rejected"; fi
  if [[ -d "$previous/Contents" ]]; then
    mv "$previous/Contents" "$app/Contents"
    rmdir "$previous"
    rm "$pending/candidate"
    rmdir "$pending"
  fi
  fail 'Installation failed. Check the previous installation before trying again.'
fi
echo "Built $app"
if [[ -d "$previous/Contents" ]]; then
  echo 'After real menu bar tests, run zsh build.sh --finish. On failure, quit Tuck and run zsh build.sh --rollback.'
fi
