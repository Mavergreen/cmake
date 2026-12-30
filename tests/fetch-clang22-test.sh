#!/bin/sh
# platform: host-agnostic
set -eu
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
fail() { echo "FAIL: $1"; exit 1; }
t="$(mktemp -d "${TMPDIR:-/tmp}/cmake-clang22-test.XXXXXX")"; trap 'rm -rf "$t"' EXIT INT TERM
# spec: Shipyard's clang22-siblings-test.sh covers package selection and verification.
#       Here the wrapper must pass its pin directory and check the returned prefix.
mkdir -p "$t/sy"
tools='clang clang++ ld64.lld llvm-lipo llvm-ar llvm-ranlib llvm-otool llvm-nm llvm-strings llvm-strip llvm-objdump'
cat > "$t/sy/fetch_clang22.sh" <<EOF2
#!/bin/sh
set -eu
[ "\$#" = 1 ] && [ "\$1" = "$ROOT/components/clang22" ] || exit 1
d="$t/cache/\$CLANG22_HOST/clang22"
[ "\$CLANG22_HOST" != mac ] || d=\$d-cross
mkdir -p "\$d/bin" "\$d/lib"
for b in $tools; do [ "\$b" = "\${FAKE_MISSING:-}" ] || { printf '#!/bin/sh\n' > "\$d/bin/\$b"; chmod +x "\$d/bin/\$b"; }; done
echo "\$d"
EOF2
run() { SHIPYARD_SCRIPTS="$t/sy" sh "$ROOT/build/fetch-clang22.sh"; }
p="$(CLANG22_HOST=mac run)" || fail "a modern Mac's fetch failed"
[ "$p" = "$t/cache/mac/clang22-cross" ] || fail "wrong cross prefix: $p"
p="$(CLANG22_HOST=mac109 run)" || fail "10.9's fetch failed"
[ "$p" = "$t/cache/mac109/clang22" ] || fail "wrong native prefix: $p"
rm -rf "$t/cache"
if FAKE_MISSING=llvm-ranlib CLANG22_HOST=mac run > "$t/out" 2>&1; then fail "a prefix lacking llvm-ranlib must be refused"; fi
grep -q 'llvm-ranlib' "$t/out" || fail "the refusal must name llvm-ranlib (got: $(cat "$t/out"))"
if grep -n 'pkgutil' "$ROOT/build/fetch-clang22.sh" | grep -v '^[0-9]*:#'; then
  fail "fetch-clang22.sh reads no receipts: shipyard's fetch_clang22.sh reads the installed manifest through stevedore"
fi
echo "PASS: fetch-clang22"
