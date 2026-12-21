#!/bin/sh
# platform: host-agnostic
#   usage: package.sh TREE VERSION OUT     makes the standalone archive OUT/cmake-VERSION-macos-universal.tar.gz
#          from a build.sh tree and the openssl35 and ca-certs it bundles under deps/, then derives from it
#          OUT/cmake-VERSION.pkg, rooted at /usr/local/mavergreen/cmake, whose deps/ are links to the products
#          it requires, with its updater (an x86_64-only tree: -macos-x86_64.tar.gz and
#          cmake-VERSION-x86_64-dev.pkg, never published); prints the pkg. CMAKE_UPDATER_APP names a built cmake-updater.app to package
#          instead of building one. build-info records the build tools that $WORK/build-tools.txt and the
#          updater's build-tools.txt name.
set -eu
REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
. "$REPO_ROOT/build/versions.sh"
. "$REPO_ROOT/build/msc.sh"
T="${1:?usage: package.sh TREE VERSION OUT}"; VER="${2:?usage: package.sh TREE VERSION OUT}"; OUT="${3:?usage: package.sh TREE VERSION OUT}"
for b in cmake ctest cpack; do
  [ -x "$T/bin/$b" ] || { echo "package: no $T/bin/$b -- run build/build.sh first" >&2; exit 1; }
done
case "$VER" in "$KITWARE_VERSION"-mavericks.[0-9]*) ;; *) echo "package: version '$VER' is not $KITWARE_VERSION-mavericks.N" >&2; exit 2 ;; esac
# platform: without it, cp on a Mac carries AppleDouble ._ files and extended attributes into the payload
COPYFILE_DISABLE=1; export COPYFILE_DISABLE
CL="$(sh "$REPO_ROOT/build/fetch-clang22.sh")"
archs="$("$CL/bin/llvm-lipo" -info "$T/bin/cmake" | sed -n 's/.*: //p' | xargs)"
case "$archs" in
  "x86_64 arm64") host=x86_64,arm64; suffix=; variant=release; aarch=universal ;;
  x86_64) host=x86_64; suffix=-x86_64-dev; variant=dev; aarch=x86_64 ;;
  *) echo "package: $T/bin/cmake is '$archs'; a pkg needs x86_64, with or without arm64" >&2; exit 1 ;;
esac
sh "$REPO_ROOT/build/compat-gate.sh" "$T" "$archs" >&2
app="${CMAKE_UPDATER_APP:-$(sh "$REPO_ROOT/build/build-updater.sh" "$VER")}"
[ -d "$app" ] || { echo "package: $app does not exist -- no updater app to package" >&2; exit 1; }
[ -x "$app/Contents/MacOS/$SHORT-updater" ] || { echo "package: $app has no executable Contents/MacOS/$SHORT-updater -- not a built updater" >&2; exit 1; }
uarchs="$("$CL/bin/llvm-lipo" -info "$app/Contents/MacOS/$SHORT-updater" | sed -n 's/.*: //p' | xargs)"
[ "$uarchs" = "$archs" ] || {
  echo "package: the updater is '$uarchs' but bin/cmake is '$archs'; a pkg for Apple Silicon with an x86_64-only updater asks for Rosetta -- build the updater on macOS 11 or later" >&2; exit 1; }
pr="$WORK/pkgroot"; sr="$WORK/standalone-root"; scr="$WORK/pkg-scripts"; comp="$WORK/$SHORT-component.pkg"
rm -rf "$pr" "$sr" "$scr" "$comp" "$WORK/links"; mkdir -p "$sr$(dirname "$PREFIX")" "$OUT" "$WORK/links"
rm -f "$OUT"/"$SHORT"-*.pkg "$OUT"/"$SHORT"-*-macos-*.tar.gz
cp -R "$T" "$sr$PREFIX"
# spec: packaging/cmake.standalone-bundled -- the archive carries the requires the rpath and openssl35's trust
#       reach beside it; the pkg puts relative links to the installed products at the same paths
reqs=""; set --
while read -r s p; do
  d="$(sh "$REPO_ROOT/build/fetch-deps.sh" "$s")"
  mkdir -p "$(dirname "$sr$PREFIX/$p")"; cp -R "$d" "$sr$PREFIX/$p"
  # spec: tests/package-test.sh -- fetch_product_tar.sh's cache stamps describe the fetch, not the product
  rm -f "$sr$PREFIX/$p/.mavergreen-archive-sha256" "$sr$PREFIX/$p/.mavergreen-tree-verified"
  ln -s "../../$s" "$WORK/links/$s"
  case "$s" in openssl35) v="$OPENSSL35_VERSION" ;; ca-certs) v="$CA_CERTS_VERSION" ;; esac
  reqs="$reqs --requires $s>=$v"
  set -- "$@" --pkg-only "$WORK/links/$s=$p"
done < "$REPO_ROOT/packaging/$SHORT.standalone-bundled"
# spec: INGREDIENTS.md "Source changes" -- the archive's openssl35 reads no installed openssl35's drop-ins,
#       so nothing outside the archive changes its TLS; the pkg's link reaches the installed openssl35 whole
for c in "$sr$PREFIX/deps/openssl35/etc/ssl/openssl.cnf" "$sr$PREFIX/deps/openssl35/etc/ssl/openssl.cnf.dist"; do
  awk '/^# Mavergreen: this file is replaced/ { drop = 1 }
    !drop { print }
    $0 == ".include /usr/local/mavergreen/etc/openssl35/openssl.cnf.d" { if (!drop) bad = 1; drop = 0; seen = 1 }
    END { if (drop || bad || !seen) exit 1 }' "$c" > "$c.new" \
    || { echo "package: $c has no Mavergreen drop-in block ending in the openssl.cnf.d .include to strip" >&2; exit 1; }
  mv "$c.new" "$c"
done
find "$sr" -name '._*' -delete
# platform: openssl35 refuses its tree, and its sibling ca-certs, when either is group- or world-writable, and
#           tar keeps modes (-p, and root by default): the build host's umask must not decide the archive's trust
chmod -R go-w "$sr"
archive="$(cd "$OUT" && pwd)/$SHORT-$VER-macos-$aarch.tar.gz"
sh "$SHIPYARD_SCRIPTS/stage_standalone.sh" "$sr" "$SHORT" "$VER" "$aarch" "$archive" >&2
sh "$SHIPYARD_SCRIPTS/stage_pkg_from_archive.sh" --repo "$REPO_ROOT" $reqs "$@" \
  "$archive" "$REPO_ROOT/packaging/$SHORT.standalone-bundled" "$pr" >&2
set --
find "$pr" -name '._*' -delete
# spec: README.md "Commands" -- no bare cmake, ctest or cpack in the family's link farm, where they would
#       shadow a cmake the user already has
sh "$SHIPYARD_SCRIPTS/stage_product.sh" --stage "$pr" --product "$SHORT" --name "CMake for Mavericks" \
  --version "$VER" --scripts-out "$scr" $reqs --exclude bin/cmake --exclude bin/ctest --exclude bin/cpack \
  --slim-host 'bin/*' --updater-app "$app"
sh "$SHIPYARD_SCRIPTS/build_component_pkg.sh" --root "$pr" --identifier "$IDENTIFIER" --version "$VER" \
  --install-location / --scripts "$scr" --out "$comp" >/dev/null
pkg="$(cd "$OUT" && pwd)/$SHORT-$VER$suffix.pkg"
sh "$SHIPYARD_SCRIPTS/set_install_floor.sh" --identifier "$IDENTIFIER" --title "CMake for Mavericks $VER" \
  --component "$comp" --out "$pkg" --min-os 10.9.5 --host-arch "$host" --require-scripts >/dev/null
rm -f "$comp"
set -- variant="$variant" arch="$host" prefix="$PREFIX" pkg="$(basename "$pkg")" identifier="$IDENTIFIER" \
  cmake="$KITWARE_VERSION" clang22="$CLANG22_VERSION"
for f in "$WORK/build-tools.txt" "$(dirname "$app")/build-tools.txt"; do
  [ -s "$f" ] || { echo "package: no $f -- the build tools that built what ships must be recorded" >&2; rm -f "$pkg"; exit 1; }
  while IFS= read -r l; do set -- "$@" "$l"; done < "$f"
done
rm -f "$OUT"/build-info-*.txt
sh "$SHIPYARD_SCRIPTS/build-info.sh" "$OUT/build-info-$variant.txt" "$@"
echo "$pkg"
