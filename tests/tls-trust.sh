#!/bin/sh
# platform: macOS-only -- runs a Mac cmake against an openssl s_server it starts
#   usage: tls-trust.sh [ARCHIVE|DIR]     checks that cmake's HTTPS trusts what ca-certs' compiled trust says and
#          nothing else. ARCHIVE is a cmake standalone archive (default: the one dist/cmake-*-macos-*.tar.gz),
#          DIR a tree laid out as its top directory (bin/, deps/openssl35/, deps/ca-certs/). Unpacked into a
#          scratch directory writable by no one else, its deps/openssl35 is a relocated tree that reads the
#          deps/ca-certs beside it, which each case replaces with a test store (tests/lib/test-store.sh).
#          A local s_server serves a leaf signed by a root made here. Cases: accept, env (SSL_CERT_FILE is ignored),
#          cainfo (TLS_CAINFO is the caller's anchors), deny (with TLS_CAINFO too), deny-tbs, verify-off,
#          broken (with TLS_CAINFO too), and SSL_CERT_FILE or SSL_CERT_DIR with a broken, unsafe or absent store.
#          Every refusal must be curl's verification failure (60), not a connection that never happened.
set -eu
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
. "$ROOT/tests/lib/test-store.sh"
fail() { echo "FAIL: $1"; exit 1; }
if [ $# -ge 1 ]; then A="$1"; else
  set -- "$ROOT"/dist/cmake-*-macos-*.tar.gz
  [ -f "$1" ] || { echo "no standalone archive (no dist/cmake-*-macos-*.tar.gz) -- run build/package.sh; skipping"; exit 77; }
  A="$1"
fi
for v in $(env | sed -n 's/^\(DYLD_[A-Za-z0-9_]*\)=.*/\1/p'); do unset "$v"; done
unset SSL_CERT_FILE SSL_CERT_DIR OPENSSL_CONF
W="$(mktemp -d "${TMPDIR:-/tmp}/cmake-tls-trust.XXXXXX")"; W="$(cd "$W" && pwd -P)"
srv=""
trap '[ -z "$srv" ] || kill "$srv" 2>/dev/null || true; rm -rf "$W"' EXIT INT TERM
# platform: a DIR is a dev tree with the host's modes; an archive is judged with the modes it ships (-p, as root
#           unpacks by default): openssl35 refuses its own tree, or its sibling ca-certs, when either is group-writable
if [ -d "$A" ]; then cp -R "$A" "$W/cmake" && chmod -R go-w "$W/cmake"; else
  mkdir "$W/x" && tar -xpzf "$A" -C "$W/x" || fail "cannot unpack $A"
  set -- "$W"/x/cmake-*; [ -d "$1" ] || fail "$A has no cmake-<version>/ top directory"
  mv "$1" "$W/cmake"
fi
C="$W/cmake"
[ -x "$C/bin/cmake" ] && [ -x "$C/deps/openssl35/bin/openssl" ] || fail "$A holds no bin/cmake beside deps/openssl35/bin/openssl"
openssl_bin() { "$C/deps/openssl35/bin/openssl" "$@"; }

got="$(openssl_bin version -d)"
[ "$got" = "OPENSSLDIR: \"$C/deps/openssl35/etc/ssl\"" ] || fail "the bundled openssl35 must find its own tree, not another (got $got)"

F="$W/fixture"; mkdir "$F"
cat > "$F/req.cnf" <<'EOF'
[req]
distinguished_name = dn
prompt = no
[dn]
CN = cmake tls-trust
[root]
basicConstraints = critical,CA:TRUE
keyUsage = critical,keyCertSign,cRLSign
subjectKeyIdentifier = hash
[leaf]
basicConstraints = critical,CA:FALSE
keyUsage = critical,digitalSignature
extendedKeyUsage = serverAuth
subjectAltName = DNS:localhost,IP:127.0.0.1
subjectKeyIdentifier = hash
authorityKeyIdentifier = keyid
EOF
openssl_bin req -config "$F/req.cnf" -x509 -new -newkey ec -pkeyopt ec_paramgen_curve:P-256 -nodes -days 2 \
  -subj "/CN=cmake tls-trust root" -extensions root -keyout "$F/root.key" -out "$F/root.pem" > "$W/log" 2>&1 \
  || fail "cannot make the fixture root: $(cat "$W/log")"
openssl_bin req -config "$F/req.cnf" -x509 -new -newkey ec -pkeyopt ec_paramgen_curve:P-256 -nodes -days 2 \
  -subj "/CN=localhost" -extensions leaf -CA "$F/root.pem" -CAkey "$F/root.key" \
  -keyout "$F/leaf.key" -out "$F/leaf.pem" > "$W/log" 2>&1 || fail "cannot make the fixture leaf: $(cat "$W/log")"

# platform: a port someone else holds makes s_server exit, and another listener there would answer the probe;
#           so the probe must verify against this run's root while this run's s_server is still alive
up=""
for try in 1 2 3 4 5; do
  port=$((20000 + ($$ * 7 + try * 7919) % 40000))
  # platform: the binary itself, not openssl_bin: a backgrounded function is a subshell, and killing it leaves openssl
  "$C/deps/openssl35/bin/openssl" s_server -quiet -accept "$port" -cert "$F/leaf.pem" -key "$F/leaf.key" -www > "$W/server.log" 2>&1 &
  srv=$!
  n=0
  while kill -0 "$srv" 2>/dev/null && [ "$n" -lt 50 ]; do
    if openssl_bin s_client -connect "127.0.0.1:$port" -CAfile "$F/root.pem" -verify_return_error < /dev/null > /dev/null 2>&1; then
      up=yes; break
    fi
    n=$((n + 1)); sleep 0.2
  done
  [ -z "$up" ] || break
  kill "$srv" 2>/dev/null || true; wait "$srv" 2>/dev/null || true; srv=""
done
[ -n "$up" ] || fail "no s_server of this run's answered on five ports: $(cat "$W/server.log")"

dl() {  # $1 = extra file(DOWNLOAD) options; prints STATUS=<code>;"<text>" and cmake's stderr
  printf '%s\n' "file(DOWNLOAD https://localhost:$port/ \"\${CMAKE_CURRENT_LIST_DIR}/got\" STATUS st $1)" \
    'message("STATUS=${st}")' > "$W/dl.cmake"
  env -i HOME="$HOME" PATH=/usr/bin:/bin ${2:+"$2"} "$C/bin/cmake" -P "$W/dl.cmake" 2>&1 || true
}
ok() { case "$2" in *'STATUS=0;'*) echo "ok: $1" ;; *) fail "$1: the download must succeed: $2" ;; esac; }
refused() { case "$2" in *'STATUS=60;'*) echo "ok: $1" ;; *) fail "$1: the download must fail TLS verification (curl 60): $2" ;; esac; }

test_store "$C/deps/ca-certs" accept "$F/root.pem"
ok "accept: a server chaining to a compiled-trust anchor" "$(dl '')"
test_store "$C/deps/ca-certs" none "$F/root.pem"
refused "env: SSL_CERT_FILE adds no anchor" "$(dl '' "SSL_CERT_FILE=$F/root.pem")"
ok "cainfo: TLS_CAINFO is the caller's anchors" "$(dl "TLS_CAINFO \"$F/root.pem\"")"
test_store "$C/deps/ca-certs" deny "$F/root.pem"
out="$(dl '')"
refused "deny: TLS verification is on by default, and the deny list vetoes the anchor" "$out"
case "$out" in *'trusting nothing'*) fail "deny: the refusal must come from the deny list, not a broken store: $out" ;; esac
refused "deny-cainfo: the deny list vetoes an anchor TLS_CAINFO names" "$(dl "TLS_CAINFO \"$F/root.pem\"")"
ok "verify-off: TLS_VERIFY OFF still skips verification" "$(dl 'TLS_VERIFY OFF')"
test_store "$C/deps/ca-certs" accept-2 "$F/root.pem"
ok "accept-2: a format-2 store's anchor is trusted" "$(dl '')"
test_store "$C/deps/ca-certs" deny-tbs "$F/root.pem"
out="$(dl '')"
refused "deny-tbs: a format-2 tbs-sha256 veto beats the anchor" "$out"
case "$out" in *'trusting nothing'*) fail "deny-tbs: the refusal must come from the deny list, not a broken store: $out" ;; esac
test_store "$C/deps/ca-certs" broken "$F/root.pem"
out="$(dl '')"
refused "broken: a store with an unknown format trusts nothing" "$out"
case "$out" in *"openssl35: $C/deps/ca-certs/"*"trusting nothing"*) echo "ok: broken: one line names the bundled store" ;;
  *) fail "broken: openssl35 must say it trusts nothing, naming $C/deps/ca-certs: $out" ;; esac
refused "broken-cainfo: a broken store fails even the anchors TLS_CAINFO names" "$(dl "TLS_CAINFO \"$F/root.pem\"")"
# spec: README.md "HTTPS" -- an unusable store trusts nothing; OpenSSL's own default paths would read the environment
refused "broken-env: a broken store with SSL_CERT_FILE set trusts nothing" "$(dl '' "SSL_CERT_FILE=$F/root.pem")"
mkdir "$F/hashed" && cp "$F/root.pem" "$F/hashed/$(openssl_bin x509 -in "$F/root.pem" -noout -subject_hash).0" \
  || fail "cannot make a hashed SSL_CERT_DIR"
refused "broken-env: a broken store with SSL_CERT_DIR set trusts nothing" "$(dl '' "SSL_CERT_DIR=$F/hashed")"
# platform: openssl35 refuses a world-writable or empty sibling ca-certs, then reads an installed one if there is
#           one (which does not anchor the test root); with none installed (vm-test's bare guest) the store is
#           absent, where OpenSSL's own default paths would read the environment (patch 0005)
test_store "$C/deps/ca-certs" accept "$F/root.pem"
chmod o+w "$C/deps/ca-certs"
refused "unsafe-env: an unsafe sibling ca-certs with SSL_CERT_FILE set trusts nothing" "$(dl '' "SSL_CERT_FILE=$F/root.pem")"
refused "unsafe-env: an unsafe sibling ca-certs with SSL_CERT_DIR set trusts nothing" "$(dl '' "SSL_CERT_DIR=$F/hashed")"
chmod o-w "$C/deps/ca-certs"
rm -rf "$C/deps/ca-certs/var"
refused "absent-env: an empty sibling ca-certs with SSL_CERT_FILE set trusts nothing" "$(dl '' "SSL_CERT_FILE=$F/root.pem")"
test_store "$C/deps/ca-certs" accept "$F/root.pem"
ok "accept: the same server is reachable after the refusals" "$(dl '')"
echo "PASS: tls-trust ($(uname -m), $A)"
