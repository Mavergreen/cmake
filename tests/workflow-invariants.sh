#!/bin/sh
# platform: host-agnostic
set -eu
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
R="$ROOT/.github/workflows/release.yml"
fail() { echo "FAIL: $1"; exit 1; }
code="$(grep -v '^[[:space:]]*#' "$R" | sed 's/[[:space:]]#.*$//')"
line_of() { printf '%s\n' "$code" | grep -n -e "$1" | sed -n '1s/:.*//p'; }
has() { printf '%s\n' "$code" | grep -q -e "$1"; }
job() { printf '%s\n' "$code" | awk -v j="$1" '$0 ~ "^  "j":"{f=1;print;next} /^  [a-z][a-z-]*:$/{f=0} f'; }
step_if() { printf '%s\n' "$1" | awk -v p="$2" '/^      - /{if(m)print i; m=0; i=""} /^      - if: |^        if: /{i=$0; sub(/^ *(- )?if: /,"",i)} index($0,p){m=1} END{if(m)print i}'; }

printf '%s\n' "$code" | awk '/^  pull_request:/{f=1;next} f&&/branches:/{print;exit}' | grep -q '\[main\]' \
  || fail "release.yml must build pull requests to main: Renovate's automerge waits on that check"
printf '%s\n' "$code" | awk '/^  push:/{f=1;next} f&&/branches/{print;exit}' | grep -q "branches-ignore: \['renovate/\*\*'\]" \
  || fail "release.yml must build every branch push but Renovate's: a branch goes green before main does"
ver="$(job version-check)"
printf '%s\n' "$ver" | grep -q 'runs-on: ubuntu-latest' || fail "version-check must run on Linux: macOS runners are scarce"
printf '%s\n' "$code" | grep -q 'release-decision.sh' || fail "push, dispatch and reconcile must publish by one decision, release-decision.sh"
[ ! -e "$ROOT/.github/workflows/repackage-on-ingredient-bump.yml" ] || fail "no repackage caller: the push run is the one publisher"
printf '%s\n' "$code" | awk '/^  workflow_dispatch:/{f=1;next} /^  [a-z_]+:/{f=0} f' | grep -q '^      reconcile:' \
  || fail "release.yml must accept reconcile.yml's dispatch-field, reconcile=true"
grep -q 'dispatch-field: reconcile=true' "$ROOT/.github/workflows/reconcile.yml" \
  || fail "reconcile.yml must dispatch with reconcile=true, which release-decision.sh decides like a push"

build="$(job build)"
printf '%s\n' "$build" | grep -q 'runs-on: ubuntu-latest' || fail "the build job must run on Linux: it builds, tests, packages and signs both slices there, and macOS runners are scarce"
macos="$(printf '%s\n' "$code" | awk '/^  [a-z][a-z-]*:$/{j=$1} /runs-on: macos-/{print j}' | xargs)"
[ "$macos" = modern-smoke: ] || fail "the only macOS job must be modern-smoke, declared in INGREDIENTS.md (got '$macos')"
grep -qx -- '- macos-runner:release.yml:modern-smoke: .*; exit: none while the slice ships' "$ROOT/INGREDIENTS.md" \
  || fail "INGREDIENTS.md must declare modern-smoke's macOS runner, with its exit"
printf '%s\n' "$build" | grep -q 'run-repo-tests.sh" --strict-host' || fail "the Linux build must run every host-agnostic test, none skipping (--strict-host)"
printf '%s\n' "$build" | grep -q 'SPARKLE_PRIVATE_KEY: \${{ secrets.SPARKLE_PRIVATE_KEY }}' || fail "the Linux build job signs the pkg"
if job modern-smoke | grep -q 'SPARKLE_PRIVATE_KEY'; then fail "modern-smoke must not see the signing key"; fi
printf '%s\n' "$build" | grep -q 'LIPO=$CL/bin/llvm-lipo' || fail "conformance must read Mach-O with clang22's llvm-lipo and llvm-otool"
printf '%s\n' "$build" | grep -q 'name: cmake-binaries' || fail "the build must upload the tree and updater it packaged, so another host can repackage them byte for byte"
bi="$(step_if "$build" 'cmake-binaries.tar')"
[ "$bi" = "github.event_name == 'workflow_dispatch'
github.event_name == 'workflow_dispatch'" ] \
  || fail "the cmake-binaries tar and its upload run on workflow_dispatch alone, a release or a conversion proof dispatched on a branch, not on every push (got: $bi)"
want="cmake-slices-\${{ hashFiles('UPSTREAM_VERSION', 'components/clang22/version', 'components/openssl35/version', 'patches/**', 'build/*.sh') }}"
keys="$(printf '%s\n' "$build" | sed -n 's/^ *key: //p' | sort -u)"
[ "$keys" = "$want" ] && [ "$(printf '%s\n' "$build" | grep -c '^ *key: ')" = 2 ] \
  || fail "the slice cache's restore and save keys must both hash exactly this repo's CMake inputs (UPSTREAM_VERSION, components/clang22/version, patches/**, build/*.sh), so only they rebuild CMake (got '$keys')"
if printf '%s\n' "$build" | grep -q 'uses: actions/cache@'; then fail "the slice cache must be split into actions/cache/restore and actions/cache/save, so a publishing run can skip the restore"; fi
printf '%s\n' "$build" | awk '/^      - /{c=0} /if: needs\.version-check\.outputs\.publish != .yes./{c=1} c&&/uses: actions\/cache\/restore@/{ok=1} END{exit !ok}' \
  || fail "the slice restore must be skipped when publish is yes: a release builds fresh, never from slices an older shipyard@v1 (and its SDK pins) built"
printf '%s\n' "$build" | grep -q 'uses: actions/cache/save@' || fail "the slice cache must be saved after the build, or no run ever restores it"
printf '%s\n' "$build" | grep -q 'SLICE_X86_64=' && printf '%s\n' "$build" | grep -q 'SLICE_ARM64=' \
  || fail "a cache hit must reach build.sh as SLICE_X86_64 and SLICE_ARM64, so the restored slices are gated and merged like built ones"
has 'sh build/build.sh' || fail "release.yml must build cmake"
grep -q 'compat-gate.sh' "$ROOT/build/build.sh" || fail "build.sh must gate cmake as 10.9-safe before merging it"
has 'sh build/package.sh' || fail "release.yml must package cmake"
has 'run-repo-tests.sh' || fail "release.yml must run the repo's tests"
if has 'rosetta'; then fail "release.yml must not use Rosetta: the shipped x86_64 cmake runs on 10.9, in the vm-test job"; fi
if grep -q '^- rosetta:' "$ROOT/INGREDIENTS.md"; then fail "nothing uses Rosetta, so INGREDIENTS.md declares no Rosetta use"; fi
b="$(line_of 'sh build/build.sh')"; p="$(line_of 'sh build/package.sh')"; t="$(line_of 'run-repo-tests.sh')"
[ -n "$b" ] && [ -n "$p" ] && [ -n "$t" ] && [ "$b" -lt "$p" ] && [ "$p" -lt "$t" ] \
  || fail "build, then package, then run-repo-tests.sh: tree-test and package-test check what the build made"
has 'check-artifact-conformance.sh' || fail "release.yml must check artifact conformance"

vm="$(job vm-test)"
printf '%s\n' "$vm" | grep -q 'uses: Mavergreen/mavericks-vm@v1' || fail "a vm-test job must boot Mac OS X 10.9 with Mavergreen/mavericks-vm"
printf '%s\n' "$vm" | grep -q 'needs: \[version-check, build\]' || fail "vm-test must test the pkg the build job made"
printf '%s\n' "$vm" | grep -q 'installer -pkg "dist/cmake-$CMAKE_FULL_VERSION.pkg"' || fail "vm-test must install this run's pkg in the guest"
printf '%s\n' "$vm" | grep -q 'sh tests/on-target.sh "$CMAKE_FULL_VERSION"' || fail "vm-test must run tests/on-target.sh against the installed version: it is the only run of the x86_64 cmake"
printf '%s\n' "$vm" | grep -q 'packages: write' || fail "vm-test needs packages: write for mavericks-vm's shared guest cache"
# spec: README.md "Standalone archive" -- the archive is proven on a 10.9 guest with nothing installed, then the pkg
#       with the products it requires, installed in the order install-products.sh plans
printf '%s\n' "$vm" | grep -q 'install-products.sh" --fetch-to dist/deps "$@"' || fail "vm-test must fetch cmake's requires for the guest with install-products.sh --fetch-to"
printf '%s\n' "$vm" | grep -q 'sh tests/tls-trust.sh "dist/cmake-$CMAKE_FULL_VERSION-macos-universal.tar.gz"' || fail "vm-test must run tests/tls-trust.sh on the archive"
# spec: shipyard's install-products.sh -- --fetch-to writes DEST/install.sh, which installs the requires in order
printf '%s\n' "$vm" | grep -q '^ *sh dist/deps/install.sh$' \
  || fail "vm-test must install the requires with the dist/deps/install.sh that install-products.sh --fetch-to writes"
[ "$(printf '%s\n' "$vm" | grep -n 'sh dist/deps/install.sh' | cut -d: -f1)" -lt "$(printf '%s\n' "$vm" | grep -n 'installer -pkg "dist/cmake-' | cut -d: -f1)" ] \
  || fail "vm-test must install the requires before cmake's pkg, whose preinstall refuses without them"
[ "$(printf '%s\n' "$vm" | grep -n 'tls-trust.sh' | cut -d: -f1)" -lt "$(printf '%s\n' "$vm" | grep -n 'dist/deps/install.sh' | cut -d: -f1)" ] \
  || fail "vm-test must prove the archive before anything is installed"
ms="$(job modern-smoke)"
printf '%s\n' "$ms" | grep -q 'products: "${{ steps.requires.outputs.products }}"' || fail "modern-smoke must install cmake's requires through install@v1's products"
printf '%s\n' "$ms" | grep -q 'sh tests/tls-trust.sh "dist/cmake-$CMAKE_FULL_VERSION-macos-universal.tar.gz"' || fail "modern-smoke must run tests/tls-trust.sh on the archive"
printf '%s\n' "$vm" | grep -q 'sh tests/archive-https.sh "dist/cmake-$CMAKE_FULL_VERSION-macos-universal.tar.gz" "$CMAKE_FULL_VERSION"' \
  || fail "vm-test must download through the archive's bundled store with tests/archive-https.sh"
printf '%s\n' "$ms" | grep -q 'sh tests/archive-https.sh "dist/cmake-$CMAKE_FULL_VERSION-macos-universal.tar.gz" "$CMAKE_FULL_VERSION"' \
  || fail "modern-smoke must download through the archive's bundled store with tests/archive-https.sh"
[ "$(printf '%s\n' "$vm" | grep -n 'archive-https.sh' | cut -d: -f1)" -lt "$(printf '%s\n' "$vm" | grep -n 'dist/deps/install.sh' | cut -d: -f1)" ] \
  || fail "vm-test must download through the archive before anything is installed"
[ "$(printf '%s\n' "$ms" | grep -n 'archive-https.sh' | cut -d: -f1)" -lt "$(printf '%s\n' "$ms" | grep -n 'Mavergreen/shipyard/.github/actions/install@v1' | cut -d: -f1)" ] \
  || fail "modern-smoke must download through the archive before install@v1 installs its requires"
grep -q 'dist/\*.tar.gz' "$R" || fail "the build job must upload the standalone archive"
grep -q -- '--standalone "dist/cmake-$V-macos-universal.tar.gz"' "$R" || fail "the release notes must describe the standalone archive"
printf '%s\n' "$vm" | grep -q 'sh build/launch-updater.sh' || fail "vm-test must launch the Linux-built updater on 10.9"
ms="$(job modern-smoke)"
printf '%s\n' "$ms" | grep -q 'needs: \[version-check, build\]' || fail "modern-smoke must test the pkg the build job made"
printf '%s\n' "$ms" | grep -q 'installer -pkg "dist/cmake-$CMAKE_FULL_VERSION.pkg"' || fail "modern-smoke must install this run's pkg"
printf '%s\n' "$ms" | grep -q 'sh tests/on-target.sh "$CMAKE_FULL_VERSION"' || fail "modern-smoke must run the on-target test: it is the only run of the arm64 cmake"
printf '%s\n' "$ms" | grep -q 'sh build/launch-updater.sh' || fail "modern-smoke must launch the Linux-built updater on Apple Silicon"
guard="github.event_name != 'pull_request' || github.event.pull_request.head.repo.full_name != github.repository || startsWith(github.head_ref, 'renovate/')"
for j in vm-test modern-smoke; do
  jj="$(job "$j")"
  if printf '%s\n' "$jj" | grep -q 'continue-on-error'; then fail "$j must fail the run when it fails: no continue-on-error on the job or a step"; fi
  want="$guard"; [ "$j" != modern-smoke ] || want="needs.version-check.outputs.publish == 'yes'"
  [ "$(printf '%s\n' "$jj" | sed -n 's/^    if: //p')" = "$want" ] || fail "$j's if: must be exactly: $want (modern-smoke runs only in a run that publishes)"
  if printf '%s\n' "$jj" | grep -q -e '^      - if: ' -e '^        if: '; then fail "$j's steps run unconditionally: a skipped step is a smoke that did not run"; fi
done
if has 'secrets: inherit'; then fail "no job inherits every secret: the signing key reaches the build's signing step and scan alone"; fi
pn="$(printf '%s\n' "$code" | awk '/^  publish:/{f=1;next} /^  [a-z][a-z-]*:$/{f=0} f&&/needs:/')"
printf '%s\n' "$pn" | grep -q 'vm-test' || fail "publish must wait for vm-test: a cmake that did not run on 10.9 must not ship"
printf '%s\n' "$pn" | grep -q 'modern-smoke' || fail "publish must wait for modern-smoke: an arm64 cmake that did not run must not ship"
job retry | grep -q 'uses: Mavergreen/shipyard/.github/workflows/retry-release.yml@v1' || fail "a retry job must recover a publish that lost its tag"
req="$(job required)"
printf '%s\n' "$req" | grep -q 'name: required (release)' && printf '%s\n' "$req" | grep -q 'if: always()' \
  && printf '%s\n' "$req" | grep -q 'needs: \[version-check, build, vm-test, modern-smoke, scan, publish, retry\]' \
  && printf '%s\n' "$req" | grep -q 'uses: Mavergreen/shipyard/.github/actions/required-gate@v1' \
  || fail "a 'required (release)' job must always run, need every other job and judge them with required-gate@v1"

notes="$(line_of 'release-notes.sh')"; state="$(line_of 'release-state-record.sh')"
sign="$(line_of 'sign_and_appcast.sh')"; publish="$(line_of 'publish-release.yml')"
[ -n "$notes" ] && [ -n "$state" ] && [ -n "$sign" ] && [ -n "$publish" ] \
  || fail "release.yml must generate notes, record the state, sign the appcast and publish"
[ "$notes" -lt "$state" ] && [ "$state" -lt "$sign" ] && [ "$sign" -lt "$publish" ] \
  || fail "notes, then the state marker, then signing, then publishing: the appcast and the Release must carry the same notes"
has 'sign_and_appcast.sh" --product cmake --feed-dir dist' || fail "the appcast must be cmake.xml, signed by sign_and_appcast.sh"
has 'scan-for-key.yml' || fail "a signing run must scan its logs for the key before publishing"
for j in scan publish; do
  job "$j" | grep -q 'artifact: mavergreen-cmake' || fail "$j must use only the mavergreen-cmake artifact"
done
echo "PASS: workflow invariants"
