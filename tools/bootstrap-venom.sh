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
    # Pinned Blood v0.0.23 does not know the Venom f32/f64 round/round_even intrinsics yet;
    # stage1 uses pure-Blood trunc fallbacks, while stage2 and std-store compile the real intrinsics.
    cat > "$work/$1/std/math/round.blood" <<'ROUND_STAGE1'
namespace std;
pub fn std.f32.floor(x: f32) -> f32 = @intrinsic("f32_floor");
pub fn std.f32.ceil(x: f32) -> f32 = @intrinsic("f32_ceil");
pub fn std.f32.trunc(x: f32) -> f32 = @intrinsic("f32_trunc");
@inline pub fn std.f32.fract(x: f32) -> f32 { x - std.f32.trunc(x) }
pub fn std.f32.round(x: f32) -> f32 {
    let t: f32 = std.f32.trunc(x);
    let r: f32 = x - t;
    if r >= 0.5f32 { t + 1.0f32 } else if r <= -0.5f32 { t - 1.0f32 } else { t }
}
pub fn std.f32.round_ties_even(x: f32) -> f32 {
    let t: f32 = std.f32.trunc(x);
    let r: f32 = x - t;
    if r > 0.5f32 { t + 1.0f32 } else if r < -0.5f32 { t - 1.0f32 } else if r == 0.5f32 || r == -0.5f32 {
        let half: f32 = t * 0.5f32;
        if std.f32.trunc(half) == half { t } else if r > 0.0f32 { t + 1.0f32 } else { t - 1.0f32 }
    } else { t }
}
pub fn std.f64.floor(x: f64) -> f64 = @intrinsic("f64_floor");
pub fn std.f64.ceil(x: f64) -> f64 = @intrinsic("f64_ceil");
pub fn std.f64.trunc(x: f64) -> f64 = @intrinsic("f64_trunc");
@inline pub fn std.f64.fract(x: f64) -> f64 { x - std.f64.trunc(x) }
pub fn std.f64.round(x: f64) -> f64 {
    let t: f64 = std.f64.trunc(x);
    let r: f64 = x - t;
    if r >= 0.5 { t + 1.0 } else if r <= -0.5 { t - 1.0 } else { t }
}
pub fn std.f64.round_ties_even(x: f64) -> f64 {
    let t: f64 = std.f64.trunc(x);
    let r: f64 = x - t;
    if r > 0.5 { t + 1.0 } else if r < -0.5 { t - 1.0 } else if r == 0.5 || r == -0.5 {
        let half: f64 = t * 0.5;
        if std.f64.trunc(half) == half { t } else if r > 0.0 { t + 1.0 } else { t - 1.0 }
    } else { t }
}
ROUND_STAGE1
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
