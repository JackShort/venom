#!/bin/sh
# tools/bootstrap-venom.sh <out-dir>: builds Venom and its sealed std-store from this checkout,
# starting from the Blood release pinned in .github/release/seed.json.
#
# The pinned Blood cannot load the engine math in `std/`: its operators, swizzles and `@deterministic`
# exist only in Venom. The compiler does not use that math. So stage 1 leaves those files out, and
# stage 2, a real Venom, builds the whole tree again.
#
#   BLOOD_SEED_DIR=<dir> .github/release/seed.sh macos-arm64      # once: fetch and verify the seed
#   PATH="<dir>:$PATH" tools/bootstrap-venom.sh ~/.blood/toolchains/venom-v5
#
# Writes <out-dir>/bin/venom and <out-dir>/std-store. Use them as VENOM_BIN and BLOOD_STD_STORE.
# <out-dir>/work holds the stages and can be removed.
set -eu
die() { printf 'bootstrap-venom.sh: %s\n' "$*" >&2; exit 1; }

[ $# -eq 1 ] || die 'usage: tools/bootstrap-venom.sh <out-dir>'
root=$(CDPATH='' cd -P -- "$(dirname -- "$0")/.." && pwd)
mkdir -p "$1/bin" "$1/work"
out=$(CDPATH='' cd -P -- "$1" && pwd)
work=$out/work
seed=${BLOOD_SEED:-$(command -v blood || true)}
[ -x "$seed" ] || die 'no seed compiler: put the pinned `blood` on PATH or set BLOOD_SEED'
want=$(sed -n 's/.*"tag": *"v\([^"]*\)".*/\1/p' "$root/.github/release/seed.json")
"$seed" --version | grep -q "^blood $want " ||
  die "the seed is '$("$seed" --version)', but .github/release/seed.json pins $want"

# Files of std/ that only Venom can load.
venom_only='std/math/vec.blood std/math/vec_tests.blood std/shader.blood'

# build <stage> <compiler>
build() {
  rm -rf "$work/$1"
  sh "$root/tools/stage-bootstrap-ws.sh" "$work/$1" "$root"
  if [ "$1" = stage1 ]; then
    for file in $venom_only; do rm -f "$work/$1/$file"; done
  fi
  echo "==> $1, built by $("$2" --version)"
  (cd "$work/$1" && BLOOD_STD_STORE=0 "$2" --db "$work/db-$1" build blood.drive.main -o "$work/venom-$1")
}
build stage1 "$seed"
build stage2 "$work/venom-stage1"

echo '==> std-store'
(cd "$work/stage2" && BLOOD_STD_STORE=0 "$work/venom-stage2" --db "$work/db-stage2" build --std-store "$out/std-store")
mv -f "$work/venom-stage2" "$out/bin/venom"
echo "ok: $out/bin/venom ($("$out/bin/venom" --version)) and $out/std-store"
