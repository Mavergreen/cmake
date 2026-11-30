#!/bin/sh
# platform: host-agnostic
set -eu
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
fail() { echo "FAIL: $1"; exit 1; }
t="$(mktemp -d "${TMPDIR:-/tmp}/linux-host.XXXXXX")"; trap 'rm -rf "$t"' EXIT
mkdir -p "$t/repo" "$t/sy" "$t/cl/bin"
cp -R "$ROOT/build" "$ROOT/components" "$t/repo/"; cp "$ROOT/UPSTREAM_VERSION" "$t/repo/"
for b in clang clang++ ld64.lld llvm-lipo llvm-ar llvm-ranlib llvm-otool llvm-nm llvm-strings llvm-strip llvm-objdump; do
  printf '#!/bin/sh\nexit 0\n' > "$t/cl/bin/$b"; chmod +x "$t/cl/bin/$b"
done
printf '#!/bin/sh\nprintf "%%s\\n" "$1" > "$CALLS"; printf "%%s\\n" "$PREFIX"\n' > "$t/sy/fetch_clang22.sh"
printf '#!/bin/sh\necho "setup-sdk must not run: shipyard wires the SDKs" >&2; exit 1\n' > "$t/cl/bin/setup-sdk"; chmod +x "$t/cl/bin/setup-sdk"
export CALLS="$t/calls" PREFIX="$t/cl" SHIPYARD_SCRIPTS="$t/sy"
[ "$(sh "$t/repo/build/fetch-clang22.sh")" = "$t/cl" ] || fail "fetch-clang22.sh must print the prefix shipyard's fetch_clang22.sh gives, and leave its SDKs to it"
[ "$(cd "$(cat "$CALLS")" && pwd -P)" = "$(cd "$t/repo/components/clang22" && pwd -P)" ] || fail "fetch-clang22.sh must hand shipyard the components/clang22 pin (calls: $(cat "$CALLS"))"
rm "$t/cl/bin/llvm-ranlib"
if sh "$t/repo/build/fetch-clang22.sh" >/dev/null 2>&1; then fail "a prefix lacking llvm-ranlib must be refused"; fi
echo 'PASS: fetch-clang22.sh takes shipyard'"'"'s clang22 prefix and refuses one missing a tool'
