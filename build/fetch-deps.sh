#!/bin/sh
# platform: host-agnostic
#   usage: fetch-deps.sh SHORT     prints $WORK/deps/SHORT, the pinned release of SHORT (openssl35 or ca-certs)
#          that cmake links and its standalone archive bundles: the product's macos-universal standalone
#          archive, verified against its release's SHA256SUMS. Every host takes the same archive: fetch_product_tar.sh
#          needs no python3 (shipyard 1.0.1130 on).
set -eu
REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
. "$REPO_ROOT/build/versions.sh"
. "$REPO_ROOT/build/msc.sh"
S="${1:?usage: fetch-deps.sh SHORT}"
case "$S" in
  openssl35) V="$OPENSSL35_VERSION" ;;
  ca-certs) V="$CA_CERTS_VERSION" ;;
  *) echo "fetch-deps: '$S' is not one of cmake's bundled requires (openssl35, ca-certs)" >&2; exit 2 ;;
esac
D="$WORK/deps/$S"
sh "$SHIPYARD_SCRIPTS/fetch_product_tar.sh" --platform macos-universal "$S" "$V" "$D" >/dev/null
echo "$D"
