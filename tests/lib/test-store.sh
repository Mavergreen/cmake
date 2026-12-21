# platform: host-agnostic
#   usage: . tests/lib/test-store.sh; test_store CA_CERTS STATE CERT
#          Makes CA_CERTS/var/trust/system/current a compiled-trust build as ca-certs' CONSUMER.md describes
#          (format, deny, keychain-anchors.pem, bundle-anchors.pem), for openssl35 to read beside itself:
#          STATE accept anchors CERT; deny anchors CERT and denies its sha256; broken has a format line no
#          consumer reads; none anchors nothing; accept-2 is accept, and deny-tbs anchors CERT and denies its
#          tbs-sha256, both in format 2, the format ca-certs compiles when every veto is global. Everything
#          is writable by its owner alone, which openssl35
#          requires of a sibling ca-certs before it reads it. Reports through the caller's fail().
test_store() {
  _ts_ca="$1"; _ts_state="$2"; _ts_cert="$3"
  rm -rf "$_ts_ca/var"
  _ts_b="$_ts_ca/var/trust/builds/$_ts_state"
  mkdir -p "$_ts_b" || fail "cannot create $_ts_b"
  case "$_ts_state" in *-2|*-tbs) echo 'mavergreen-trust 2' ;; *) echo 'mavergreen-trust 1' ;; esac > "$_ts_b/format"
  : > "$_ts_b/deny"; : > "$_ts_b/keychain-anchors.pem"; : > "$_ts_b/bundle-anchors.pem"
  case "$_ts_state" in
    accept|accept-2) cp "$_ts_cert" "$_ts_b/bundle-anchors.pem" ;;
    deny-tbs)
      cp "$_ts_cert" "$_ts_b/bundle-anchors.pem"
      # spec: CONSUMER.md 2 -- the tbsCertificate as it appears in the certificate, after the outer header
      openssl_bin x509 -in "$_ts_cert" -outform DER -out "$_ts_b.der" 2>/dev/null || fail "cannot read $_ts_cert"
      _ts_hl="$(openssl_bin asn1parse -inform DER -in "$_ts_b.der" 2>/dev/null | sed -n '1s/.* hl=\([0-9]*\) .*/\1/p')"
      openssl_bin asn1parse -inform DER -in "$_ts_b.der" -strparse "$_ts_hl" -noout -out "$_ts_b.tbs" > /dev/null 2>&1 \
        || fail "cannot lift the tbsCertificate of $_ts_cert"
      echo "tbs-sha256 $(shasum -a 256 < "$_ts_b.tbs" | awk '{print $1}')" > "$_ts_b/deny"
      rm -f "$_ts_b.der" "$_ts_b.tbs" ;;
    deny)
      cp "$_ts_cert" "$_ts_b/bundle-anchors.pem"
      # platform: openssl35 reads its store as it starts, and this one is half made, so its complaint is dropped
      _ts_h="$(openssl_bin x509 -in "$_ts_cert" -outform DER 2>/dev/null | shasum -a 256 | awk '{print $1}')"
      echo "sha256 $_ts_h" > "$_ts_b/deny" ;;
    broken) echo 'mavergreen-trust 99' > "$_ts_b/format" ;;
    none) ;;
    *) fail "test_store: unknown state '$_ts_state'" ;;
  esac
  ln -s "../builds/$_ts_state" "$_ts_ca/var/trust/system/current" 2>/dev/null \
    || { mkdir -p "$_ts_ca/var/trust/system" && ln -s "../builds/$_ts_state" "$_ts_ca/var/trust/system/current"; } \
    || fail "cannot link $_ts_ca/var/trust/system/current"
  chmod -R go-w "$_ts_ca" || fail "cannot make $_ts_ca writable by its owner alone"
}
