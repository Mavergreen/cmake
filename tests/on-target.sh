#!/bin/sh
# platform: macOS-only -- runs the installed cmake, and PlistBuddy reads its manifest
#   usage: on-target.sh [VERSION]     checks the cmake pkg installed at /usr/local/mavergreen/cmake, which must be
#          VERSION (<upstream>-mavericks.N), as the product promises it: the release's vm-test job installs the
#          run's pkg in a 10.9 guest and runs this. With no VERSION it skips: the build host's cmake is not this build.
#          Its deps/ must reach the installed openssl35 and ca-certs, and a real HTTPS download (Kitware's SHA-256
#          list for the upstream release, from GitHub) must verify through them. MAVERGREEN_CMAKE_PREFIX replaces
#          the prefix, to rehearse against a staged tree.
set -eu
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
. "$ROOT/tests/lib/stock-cases.sh"
fail() { echo "FAIL: $1"; exit 1; }
V="${1:-}"
[ -n "$V" ] || { echo "no VERSION given: on-target.sh checks an installed pkg of a known version; skipping"; exit 77; }
P="${MAVERGREEN_CMAKE_PREFIX:-/usr/local/mavergreen/cmake}"
[ -f "$P/mavergreen.plist" ] || fail "no cmake pkg is installed at $P (no mavergreen.plist)"
got="$(/usr/libexec/PlistBuddy -c 'Print :version' "$P/mavergreen.plist")"
[ "$got" = "$V" ] || fail "$P holds cmake $got, not $V: install this run's pkg first"
for b in cmake ctest cpack; do
  [ ! -e "/usr/local/mavergreen/bin/$b" ] || fail "the link farm must hold no bare $b, which would shadow the user's own"
done
for d in openssl35 ca-certs; do
  [ "$(cd "$P/deps/$d" 2>/dev/null && pwd -P)" = "$(cd "$P/../$d" 2>/dev/null && pwd -P)" ] \
    || fail "$P/deps/$d must reach the installed $d beside the prefix"
done
t="$(mktemp -d "${TMPDIR:-/tmp}/cmake-on-target.XXXXXX")"; trap 'rm -rf "$t"' EXIT INT TERM
stock_cases "$P/bin/cmake" "${V%-mavericks.*}" "$t"
U="${V%-mavericks.*}"
printf '%s\n' "file(DOWNLOAD https://github.com/Kitware/CMake/releases/download/v$U/cmake-$U-SHA-256.txt \"$t/sums\" STATUS st)" \
  'message("STATUS=${st}")' > "$t/https.cmake"
out="$(unset SSL_CERT_FILE SSL_CERT_DIR; "$P/bin/cmake" -P "$t/https.cmake" 2>&1)" || true
case "$out" in *'STATUS=0;'*) ;; *) fail "an HTTPS download through the installed openssl35 and ca-certs must verify: $out" ;; esac
grep -q " cmake-$U.tar.gz\$" "$t/sums" || fail "the HTTPS download must be Kitware's SHA-256 list for $U"
echo "PASS: on-target ($(sw_vers -productVersion), $V)"
