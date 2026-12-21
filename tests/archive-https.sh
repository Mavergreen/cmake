#!/bin/sh
# platform: macOS-only -- runs the archive's Mac cmake against github.com
#   usage: archive-https.sh [ARCHIVE VERSION]     checks that the standalone archive, unpacked with the modes it
#          ships (tar -p, as root unpacks), downloads over HTTPS through the build-time store its deps/ca-certs
#          carries: Kitware's SHA-256 list for VERSION's upstream release, from GitHub, with no openssl35 complaint
#          about its store. tls-trust.sh replaces that store in every case; this is the one run of the store as
#          shipped. The release runs it on 10.9 and on Apple Silicon before anything is installed. With no
#          ARCHIVE it skips.
set -eu
fail() { echo "FAIL: $1"; exit 1; }
[ $# -eq 2 ] || { echo "no ARCHIVE and VERSION given: archive-https.sh checks a built archive; skipping"; exit 77; }
A="$1"; V="$2"; U="${V%-mavericks.*}"
[ -f "$A" ] || fail "no archive at $A"
unset SSL_CERT_FILE SSL_CERT_DIR OPENSSL_CONF
W="$(mktemp -d "${TMPDIR:-/tmp}/cmake-archive-https.XXXXXX")"; W="$(cd "$W" && pwd -P)"
trap 'rm -rf "$W"' EXIT INT TERM
tar -xpzf "$A" -C "$W" || fail "cannot unpack $A"
C="$W/cmake-$V"
[ -x "$C/bin/cmake" ] || fail "$A has no cmake-$V/bin/cmake"
# platform: openssl35 refuses its own tree, and its sibling ca-certs, when either is group- or world-writable, and
#           then silently reads an installed openssl35 and ca-certs: a host with them would hide it
got="$("$C/deps/openssl35/bin/openssl" version -d)"
[ "$got" = "OPENSSLDIR: \"$C/deps/openssl35/etc/ssl\"" ] || fail "the archive's openssl35 must read its own tree (got $got)"
wr="$(find "$C" ! -type l \( -perm -g+w -o -perm -o+w \) | sed 3q)"
[ -z "$wr" ] || fail "nothing in the archive may be group- or world-writable: $(echo $wr)"
printf '%s\n' "file(DOWNLOAD https://github.com/Kitware/CMake/releases/download/v$U/cmake-$U-SHA-256.txt \"$W/sums\" STATUS st)" \
  'message("STATUS=${st}")' > "$W/https.cmake"
out="$(env -i HOME="$HOME" PATH=/usr/bin:/bin "$C/bin/cmake" -P "$W/https.cmake" 2>&1)" || true
case "$out" in *'openssl35:'*) fail "the archive's openssl35 must read its bundled store without complaint: $out" ;; esac
case "$out" in *'STATUS=0;'*) ;; *) fail "an HTTPS download through the archive's bundled store must verify: $out" ;; esac
grep -q " cmake-$U.tar.gz\$" "$W/sums" || fail "the HTTPS download must be Kitware's SHA-256 list for $U"
echo "PASS: archive-https ($(uname -m), $V)"
