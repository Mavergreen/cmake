#!/bin/sh
# platform: host-agnostic
#   usage: tls-link-test.sh [TREE]     checks that a built tree's cmake, ctest and cpack reach TLS only through
#          openssl35: one rpath into the archive's deps/openssl35, its two dylibs and nothing else beyond the
#          OS, curl's OpenSSL backend compiled in, no CA file or directory compiled in, no Apple verifier (SecTrust),
#          and no SSL_CERT_FILE or SSL_CERT_DIR read by cmake itself
set -eu
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
. "$ROOT/build/versions.sh"; . "$ROOT/build/msc.sh"
fail() { echo "FAIL: $1"; exit 1; }
T="${1:-$TREE}"
[ -x "$T/bin/cmake" ] || { echo "not built (no $T/bin/cmake) -- run build/build.sh; skipping"; exit 77; }
CL="$(sh "$ROOT/build/fetch-clang22.sh")"
LIPO="$CL/bin/llvm-lipo"; OBJDUMP="$CL/bin/llvm-objdump"; STRINGS="$CL/bin/llvm-strings"; NM="$CL/bin/llvm-nm"
want_rpath='@executable_path/../deps/openssl35/lib'
want_loads='@rpath/libcrypto.3.dylib @rpath/libssl.3.dylib'
archs="$("$LIPO" -info "$T/bin/cmake" | sed -n 's/.*: //p' | xargs)"
for b in cmake ctest cpack; do
  f="$T/bin/$b"
  for a in $archs; do
    rp="$("$OBJDUMP" --macho --arch="$a" --private-headers "$f" | awk '/cmd LC_RPATH/ { r = 1 } r && $1 == "path" { print $2; r = 0 }' | xargs)"
    [ "$rp" = "$want_rpath" ] || fail "bin/$b ($a) must carry exactly the rpath $want_rpath (got '$rp')"
    ext="$("$OBJDUMP" --macho --arch="$a" --dylibs-used "$f" | sed 1d | awk '{print $1}' | grep -v -e '^/usr/lib/' -e '^/System/' | sort | xargs)"
    [ "$ext" = "$want_loads" ] || fail "bin/$b ($a) must load exactly $want_loads beyond the OS (got '$ext')"
    ! "$OBJDUMP" --macho --arch="$a" --dylibs-used "$f" | grep -q 'Security.framework' \
      || fail "bin/$b ($a) must not load Security.framework: curl's Apple verifier would bypass openssl35's trust"
    ! "$NM" -u --arch="$a" "$f" | grep -q '_SecTrust' || fail "bin/$b ($a) must call no SecTrust function"
    # spec: README.md "HTTPS" -- with ca-certs absent, OpenSSL's default paths read SSL_CERT_FILE and SSL_CERT_DIR,
    #       so curl's fallback asks openssl35 for its compiled trust first (patch 0005)
    ! "$STRINGS" "$f" | grep -q 'OpenSSL default paths (fallback)' \
      || "$NM" -u --arch="$a" "$f" | grep -q '_ossl_x509_mavergreen_trust_state$' \
      || fail "bin/$b ($a) falls back to OpenSSL's default paths without asking openssl35 for its compiled trust: with ca-certs absent that reads SSL_CERT_FILE"
  done
done
# spec: README.md "HTTPS" -- cmake, ctest and cpack each link the bundled curl and cmCurl, so each is scanned
for b in cmake ctest cpack; do
  s="$("$STRINGS" "$T/bin/$b")"
  # spec: README.md "HTTPS" -- curl formats its OpenSSL version at run time, so the backend is proven by its
  #       symbol, and 3.5 by the libssl.3 and libcrypto.3 loads above
  case "$s" in *_Curl_ssl_openssl*) ;; *) fail "bin/$b's curl must use its OpenSSL backend (no _Curl_ssl_openssl)" ;; esac
  for p in /etc/ssl /etc/pki ca-certificates.crt ca-bundle.crt cert.pem; do
    case "$s" in *"$p"*) fail "bin/$b must compile in no CA file or directory, but holds '$p'" ;; esac
  done
  # spec: README.md "HTTPS" -- with no CA file or directory, curl must fall back to openssl35's default store;
  #       its message for that is a literal only a build with CURL_CA_FALLBACK carries
  case "$s" in *'OpenSSL default paths (fallback)'*) ;; *) fail "bin/$b's curl must fall back to openssl35's default store (built without CURL_CA_FALLBACK)" ;; esac
  # platform: CURL_CA_BUNDLE and CURL_CA_PATH are FILEPATH cache entries, so a -D of "none" without its type
  #           becomes an absolute path under the build directory, which curl then loads as its only anchors
  ! printf '%s\n' "$s" | grep -q '^/.*/none$' || fail "bin/$b must name no CA file or directory, but holds $(printf '%s\n' "$s" | grep '^/.*/none$' | head -1)"
  for e in SSL_CERT_FILE SSL_CERT_DIR; do
    case "$s" in *"$e"*) fail "bin/$b must not read $e: the family honours no environment override of trust" ;; esac
  done
done
echo "PASS: tls-link ($archs)"
