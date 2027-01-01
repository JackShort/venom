#!/bin/sh
# tools/bootstrap-venom.sh [--two-stage] [--no-cache] <out-dir>:
# Builds Venom and its sealed std-store from this checkout.
#
# Fast path (default when an existing Venom binary is available via VENOM_SEED or
# ~/.blood/toolchains/venom-*/venom):
#   Existing Venom already parses Venom's std/ (vec, shader, round intrinsics, @deterministic),
#   so it compiles `blood.drive.main` at full Release (-O3) in 1 stage using a persistent
#   incrementally synced bootstrap workspace and shared external BLOOD_CACHE_DIR (objs/),
#   then seals `std-store` with the newly built Venom binary. If the 1-stage build fails
#   because std/ names an intrinsic the seed does not have yet, the same seed builds the 2 stages
#   below, where stage1 gets a std/ without the new names. If that fails too, it falls back to the
#   2-stage upstream Blood bootstrap.
#
# 2-stage path (--two-stage, VENOM_TWO_STAGE=1, or no Venom seed installed):
#   Starts from the upstream Blood release pinned in .github/release/seed.json.
#   Builds throwaway stage1 at --opt 1 (override with VENOM_STAGE1_OPT), then builds full
#   Release (-O3) stage2 and seals `std-store` with stage2.
#
# Last step (not on Windows or in CI): builds the compiler once more with ThinLTO and a profile of its own
#   work, as upstream's releases are built. That takes about a fifth off `check` and `lint`, and several
#   minutes once per version. VENOM_PGO=0 leaves it out, VENOM_PGO=1 asks for it in CI too.
#
# Writes <out-dir>/bin/venom(.exe) and <out-dir>/std-store.
set -eu
die() { printf 'bootstrap-venom.sh: %s\n' "$*" >&2; exit 1; }

two_stage="${VENOM_TWO_STAGE:-0}"
use_cache=1
if [ "${VENOM_BOOTSTRAP_NO_CACHE:-0}" = "1" ]; then use_cache=0; fi

while [ $# -gt 0 ]; do
  case "$1" in
    --two-stage) two_stage=1 ;;
    --no-cache) use_cache=0 ;;
    -h|--help)
      sed -n '2,24p' "$0"
      exit 0
      ;;
    -*)
      die "unknown option: $1 (usage: tools/bootstrap-venom.sh [--two-stage] [--no-cache] <out-dir>)"
      ;;
    *)
      break
      ;;
  esac
  shift
done

[ $# -eq 1 ] || die 'usage: tools/bootstrap-venom.sh [--two-stage] [--no-cache] <out-dir>'

case "$(uname -s)" in
  MINGW*|MSYS*|CYGWIN*) is_win=1; exe=.exe ;;
  *) is_win=0; exe="" ;;
esac

to_native_path() {
  if [ "$is_win" -eq 1 ] && command -v cygpath >/dev/null 2>&1; then
    cygpath -m "$1"
  else
    printf '%s\n' "$1"
  fi
}

root=$(CDPATH='' cd -P -- "$(dirname -- "$0")/.." && pwd)
mkdir -p "$1/bin" "$1/work"
out=$(CDPATH='' cd -P -- "$1" && pwd)
work=$out/work

# Help older seeds (e.g. upstream Blood v0.0.28) discover Homebrew keg-only libLLVM on macOS
# so stage1 compiles in-process instead of spawning hundreds of clang processes.
if [ "$(uname -s)" = "Darwin" ] && [ -z "${BLOOD_LIBLLVM:-}" ]; then
  for cand in \
    "/opt/homebrew/opt/llvm@23/lib/libLLVM.23.1.dylib" \
    "/opt/homebrew/opt/llvm@22/lib/libLLVM.dylib" \
    "/opt/homebrew/opt/llvm/lib/libLLVM.23.1.dylib" \
    "/opt/homebrew/opt/llvm/lib/libLLVM.dylib" \
    "/usr/local/opt/llvm@23/lib/libLLVM.23.1.dylib" \
    "/usr/local/opt/llvm@22/lib/libLLVM.dylib" \
    "/usr/local/opt/llvm/lib/libLLVM.dylib"; do
    if [ -f "$cand" ]; then
      export BLOOD_LIBLLVM="$cand"
      break
    fi
  done
fi

# Ensure a shared outside-checkout 0700 BLOOD_CACHE_DIR so objs/ and thinlto caches are reused
# across compiler bootstraps (matching Blood's k2-stage2.sh).
if [ -z "${BLOOD_CACHE_DIR:-}" ]; then
  if [ "$is_win" -eq 1 ]; then
    win_base=$(cygpath -u "${LOCALAPPDATA:-$HOME/AppData/Local}")
    cache_dir="$win_base/psychoengine-blood"
  else
    cache_dir="${HOME}/.cache/psychoengine-blood"
  fi
  mkdir -p "$cache_dir"
  if [ "$is_win" -eq 0 ]; then chmod 700 "$cache_dir" 2>/dev/null || true; fi
  export BLOOD_CACHE_DIR="$(to_native_path "$cache_dir")"
fi
if [ -z "${BLOOD_DB:-}" ]; then unset BLOOD_DB || true; fi

# Persistent outside-checkout workspace & per-stage DB cache so incremental Venom updates
# preserve unchanged file mtimes/inodes (sources.stat + K2 memos + build_product_hit).
persist_root=""
if [ "$use_cache" -eq 1 ]; then
  if [ -n "${VENOM_BOOTSTRAP_CACHE:-}" ]; then
    persist_root="$VENOM_BOOTSTRAP_CACHE"
  elif [ "$is_win" -eq 1 ]; then
    persist_root="$(cygpath -u "${LOCALAPPDATA:-$HOME/AppData/Local}")/psychoengine-blood/bootstrap"
  else
    persist_root="$HOME/.blood/cache/bootstrap"
  fi
  mkdir -p "$persist_root/bin"
  if [ "$is_win" -eq 0 ]; then chmod 700 "$persist_root" 2>/dev/null || true; fi
fi

# Sync the 6-package compiler bootstrap closure (tools/bootstrap-members.txt) into <dst>.
# Preserves mtime/inode on byte-identical files so Venom's stat/memo/product caches stay warm.
sync_bootstrap_ws() {
  dst=$1
  stage_kind=$2
  py=""
  if [ "$use_cache" -eq 1 ]; then
    if command -v python3 >/dev/null 2>&1 && python3 -c 'import sys; sys.exit(0 if sys.version_info[0] >= 3 else 1)' >/dev/null 2>&1; then
      py="python3"
    elif command -v python >/dev/null 2>&1 && python -c 'import sys; sys.exit(0 if sys.version_info[0] >= 3 else 1)' >/dev/null 2>&1; then
      py="python"
    fi
  fi
  if [ "$use_cache" -eq 1 ] && [ -n "$py" ]; then
    "$py" -B - "$root" "$dst" "$stage_kind" <<'PY'
import os
import shutil
import sys
from pathlib import Path

root = Path(sys.argv[1]).resolve()
dst = Path(sys.argv[2]).resolve()
stage_kind = sys.argv[3]

if dst == root or root in dst.parents or dst in root.parents:
    raise SystemExit(f"bootstrap-venom.sh: refusing unsafe workspace sync dst={dst}")

members_file = root / "tools/bootstrap-members.txt"
members = []
for raw in members_file.read_text(encoding="utf-8").splitlines():
    s = raw.strip()
    if not s or s.startswith("#"):
        continue
    if s.startswith("/") or ".." in Path(s).parts:
        raise SystemExit(f"bootstrap-venom.sh: invalid bootstrap member {s!r}")
    members.append(s)

# The math of std/ uses operators that only Venom knows, so the first stage, built by the pinned Blood, goes
# without. Add a file of std/ that starts to need Venom. Files in compiler/ still have to load in that Blood.
venom_only = {"std/math/vec.blood", "std/math/vec_tests.blood", "std/shader.blood"}
round_stage1 = """namespace std;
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
""".encode("utf-8")

dst.mkdir(parents=True, exist_ok=True)
wanted_files = {}

def add_file(rel: str, src: Path):
    if stage_kind == "stage1" and rel in venom_only:
        return
    wanted_files[rel] = src

add_file("package.blood", root / "package.blood")
top_members = [m for m in members if not any(m.startswith(o + "/") for o in members if o != m)]
for m in top_members:
    base = root / m
    for dirpath, dirnames, filenames in os.walk(base):
        dirnames[:] = sorted(d for d in dirnames if not (Path(dirpath) / d).is_symlink())
        for fn in sorted(filenames):
            sp = Path(dirpath) / fn
            if sp.is_symlink() or not sp.is_file():
                continue
            rel = sp.relative_to(root).as_posix()
            add_file(rel, sp)

def write_if_changed(target: Path, data: bytes):
    target.parent.mkdir(parents=True, exist_ok=True)
    if target.is_file() and not target.is_symlink():
        try:
            if target.stat().st_size == len(data) and target.read_bytes() == data:
                return
        except OSError:
            pass
    tmp = target.with_name(target.name + ".tmp")
    tmp.write_bytes(data)
    os.replace(tmp, target)

ws_text = "Workspace { members: [" + ", ".join(f'"{m}"' for m in members) + "] }\n"
write_if_changed(dst / "workspace.blood", ws_text.encode("utf-8"))
special = {"workspace.blood"}

if stage_kind == "stage1":
    wanted_files.pop("std/math/round.blood", None)
    write_if_changed(dst / "std/math/round.blood", round_stage1)
    special.add("std/math/round.blood")

for rel, src in wanted_files.items():
    target = dst / rel
    target.parent.mkdir(parents=True, exist_ok=True)
    if target.is_file() and not target.is_symlink():
        try:
            st_s = src.stat()
            st_t = target.stat()
            if st_s.st_size == st_t.st_size and src.read_bytes() == target.read_bytes():
                continue
        except OSError:
            pass
    tmp = target.with_name(target.name + ".tmp")
    shutil.copy2(src, tmp)
    os.replace(tmp, target)

keep = set(wanted_files.keys()) | special
for dirpath, dirnames, filenames in os.walk(dst, topdown=False):
    dp = Path(dirpath)
    for fn in filenames:
        p = dp / fn
        rel = p.relative_to(dst).as_posix()
        if rel not in keep:
            p.unlink(missing_ok=True)
    for dn in dirnames:
        d = dp / dn
        try:
            d.rmdir()
        except OSError:
            pass
PY
    return 0
  fi

  rm -rf "$dst"
  sh "$root/tools/stage-bootstrap-ws.sh" "$dst" "$root"
  if [ "$stage_kind" = stage1 ]; then
    for file in std/math/vec.blood std/math/vec_tests.blood std/shader.blood; do
      rm -f "$dst/$file"
    done
    cat > "$dst/std/math/round.blood" <<'ROUND_STAGE1'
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
}

# Find the newest already-installed Venom binary for the 1-stage fast path.
find_venom_seed() {
  if [ -n "${VENOM_SEED:-}" ] && [ -x "$VENOM_SEED" ]; then
    printf '%s\n' "$VENOM_SEED"
    return 0
  fi
  best=""
  best_num=-1
  for dir in "$HOME"/.blood/toolchains/venom-v*; do
    bin="$dir/venom$exe"
    [ -x "$bin" ] || continue
    base=${dir##*/venom-v}
    case "$base" in
      ''|*[!0-9]*) continue ;;
    esac
    if [ "$base" -gt "$best_num" ] && "$bin" --version >/dev/null 2>&1; then
      best="$bin"
      best_num="$base"
    fi
  done
  if [ -n "$best" ]; then
    printf '%s\n' "$best"
    return 0
  fi
  return 1
}

stage_ws_dir() {
  if [ -n "$persist_root" ]; then
    printf '%s/ws-%s\n' "$persist_root" "$1"
  else
    printf '%s/%s\n' "$work" "$1"
  fi
}

stage_db_dir() {
  if [ -n "$persist_root" ]; then
    printf '%s/db-%s\n' "$persist_root" "$1"
  else
    printf '%s/db-%s\n' "$work" "$1"
  fi
}

stage_raw_bin() {
  if [ -n "$persist_root" ]; then
    printf '%s/bin/venom-%s.raw%s\n' "$persist_root" "$1" "$exe"
  else
    printf '%s/venom-%s%s\n' "$work" "$1" "$exe"
  fi
}

# Builds a throwaway stage1 with the seed compiler $1, then the full Release stage2 with stage1.
# Sets built_bin and std_ws, or returns 1 and leaves them alone.
build_two_stages() {
  seed=$1
  stage1_opt="${VENOM_STAGE1_OPT:-1}"
  ws1=$(stage_ws_dir stage1)
  db1=$(stage_db_dir stage1)
  raw1=$(stage_raw_bin stage1)
  sync_bootstrap_ws "$ws1" stage1 || return 1
  echo "==> stage1 (--opt $stage1_opt), built by $("$seed" --version)"
  (cd "$ws1" && BLOOD_STD_STORE=0 "$seed" --db "$(to_native_path "$db1")" build --opt "$stage1_opt" blood.drive.main -o "$(to_native_path "$raw1")") || return 1
  cp -f "$raw1" "$work/venom-stage1$exe" || return 1
  chmod +x "$work/venom-stage1$exe" 2>/dev/null || true

  ws2=$(stage_ws_dir stage2)
  db2=$(stage_db_dir stage2)
  raw2=$(stage_raw_bin stage2)
  sync_bootstrap_ws "$ws2" stage2 || return 1
  echo "==> stage2 (-O3), built by $("$work/venom-stage1$exe" --version)"
  (cd "$ws2" && BLOOD_STD_STORE=0 "$work/venom-stage1$exe" --db "$(to_native_path "$db2")" build blood.drive.main -o "$(to_native_path "$raw2")") || return 1
  cp -f "$raw2" "$work/venom-stage2$exe" || return 1
  chmod +x "$work/venom-stage2$exe" 2>/dev/null || true
  built_bin="$work/venom-stage2$exe"
  std_ws="$ws2"
}

# Finds the llvm-profdata that fits the LLVM we compile with. Puts that LLVM's clang first on PATH, as its
# profile runtime has to write what this llvm-profdata reads.
find_profdata() {
  [ "$is_win" -eq 0 ] || return 1
  if [ -n "${BLOOD_LIBLLVM:-}" ]; then
    llvm_bin="$(dirname -- "$BLOOD_LIBLLVM")/../bin"
    if [ -x "$llvm_bin/clang" ] && [ -x "$llvm_bin/llvm-profdata" ]; then
      PATH="$(CDPATH='' cd -P -- "$llvm_bin" && pwd):$PATH"
      export PATH
    fi
  fi
  profdata=$(command -v llvm-profdata || xcrun --find llvm-profdata 2>/dev/null) && [ -x "$profdata" ]
}

# Builds the compiler of workspace $2 again with the compiler $1: with ThinLTO, and with a profile of how it
# checks itself. A profile that has a build in it too gives no faster compiler. Sets built_bin, or returns 1
# and leaves it alone. The profile stays in the bootstrap cache, so the same sources give the same compiler,
# and objects made by it stay valid.
build_with_profile() {
  plain=$1
  ws=$2
  find_profdata || { echo 'bootstrap-venom.sh: found no llvm-profdata, so the compiler is built without a profile' >&2; return 1; }
  pgo=${persist_root:-$work}/pgo
  # A database belongs to one workspace, and $ws is ws-fast for one version and ws-stage2 for the next.
  db_pgo=$(stage_db_dir "pgo-${ws##*[/-]}")
  raw_pgo=$(stage_raw_bin pgo)
  key=$(cd "$ws" && find . -type f | LC_ALL=C sort | xargs cat | cksum) || return 1
  if [ ! -s "$pgo/venom.profdata" ] || [ "$(cat "$pgo/key" 2>/dev/null)" != "$key" ]; then
    rm -rf "$pgo" || return 1
    mkdir -p "$pgo/raw" && mkdir -m 700 "$pgo/cache" || return 1
    echo '==> profile: a compiler that counts what it does'
    (cd "$ws" && BLOOD_STD_STORE=0 BLOOD_LTO=thin BLOOD_PGO_GENERATE="$pgo/raw" "$plain" --db "$db_pgo" build blood.drive.main -o "$pgo/venom-count") || return 1
    echo '==> profile: it checks itself'
    (cd "$ws" && BLOOD_STD_STORE=0 BLOOD_JOBS=4 BLOOD_THREADS=4 BLOOD_CACHE_DIR="$pgo/cache" \
      LLVM_PROFILE_FILE="$pgo/raw/venom-%p-%m.profraw" "$pgo/venom-count" --db "$pgo/db" check .) || return 1
    "$profdata" merge -o "$pgo/new.profdata" "$pgo/raw"/*.profraw || return 1
    mv -f "$pgo/new.profdata" "$pgo/venom.profdata" && printf '%s\n' "$key" > "$pgo/key" || return 1
    rm -rf "$pgo/raw" "$pgo/cache" "$pgo/db" "$pgo/venom-count"
  fi
  echo '==> compiler with ThinLTO and the profile'
  (cd "$ws" && BLOOD_STD_STORE=0 BLOOD_LTO=thin BLOOD_PGO_USE="$pgo/venom.profdata" "$plain" --db "$db_pgo" build blood.drive.main -o "$raw_pgo") || return 1
  cp -f "$raw_pgo" "$work/venom-pgo$exe" && chmod +x "$work/venom-pgo$exe" || return 1
  "$work/venom-pgo$exe" --version >/dev/null 2>&1 || return 1
  built_bin="$work/venom-pgo$exe"
}

built_bin=""
std_ws=""

# 1-stage fast path when an existing Venom compiler is installed (unless --two-stage).
if [ "$two_stage" != "1" ]; then
  venom_seed=$(find_venom_seed || true)
  if [ -n "$venom_seed" ]; then
    ws_fast=$(stage_ws_dir fast)
    db_fast=$(stage_db_dir fast)
    raw_fast=$(stage_raw_bin fast)
    sync_bootstrap_ws "$ws_fast" fast
    echo "==> fast 1-stage, built by $("$venom_seed" --version)"
    if (cd "$ws_fast" && BLOOD_STD_STORE=0 "$venom_seed" --db "$(to_native_path "$db_fast")" build blood.drive.main -o "$(to_native_path "$raw_fast")"); then
      cp -f "$raw_fast" "$work/venom-stage2$exe"
      chmod +x "$work/venom-stage2$exe" 2>/dev/null || true
      if "$work/venom-stage2$exe" --version >/dev/null 2>&1; then
        built_bin="$work/venom-stage2$exe"
        std_ws="$ws_fast"
      else
        echo "bootstrap-venom.sh: 1-stage binary failed --version; building 2 stages with the same seed" >&2
      fi
    else
      echo "bootstrap-venom.sh: 1-stage Venom seed failed; building 2 stages with the same seed" >&2
    fi
    if [ -z "$built_bin" ] && ! build_two_stages "$venom_seed"; then
      echo "bootstrap-venom.sh: 2 stages with the Venom seed failed; falling back to upstream Blood" >&2
    fi
  fi
fi

# 2-stage upstream Blood bootstrap (cold machine, --two-stage, or 1-stage fallback).
if [ -z "$built_bin" ]; then
  seed=${BLOOD_SEED:-$(command -v blood || true)}
  [ -x "$seed" ] || die 'no seed compiler: put the pinned `blood` on PATH or set BLOOD_SEED (or install an existing Venom / set VENOM_SEED)'
  want=$(sed -n 's/.*"tag": *"v\([^"]*\)".*/\1/p' "$root/.github/release/seed.json")
  "$seed" --version | grep -q "^blood $want " ||
    die "the seed is '$("$seed" --version)', but .github/release/seed.json pins $want"

  build_two_stages "$seed" || die 'the 2-stage bootstrap failed'
fi

pgo_wanted=${VENOM_PGO:-}
if [ -z "$pgo_wanted" ]; then
  if [ "$is_win" -eq 1 ] || [ -n "${CI:-}" ]; then pgo_wanted=0; else pgo_wanted=1; fi
fi
if [ "$pgo_wanted" = 1 ]; then
  build_with_profile "$built_bin" "$std_ws" || echo 'bootstrap-venom.sh: keeping the compiler without a profile' >&2
fi

echo '==> std-store'
db_std=$(stage_db_dir std)
(cd "$std_ws" && BLOOD_STD_STORE=0 VENOM_STD_ARCHIVE_FP_STRICT="${VENOM_STD_ARCHIVE_FP_STRICT:-1}" "$built_bin" --db "$(to_native_path "$db_std")" build --std-store "$(to_native_path "$out/std-store")")
mv -f "$built_bin" "$out/bin/venom$exe"
echo "ok: $out/bin/venom$exe ($("$out/bin/venom$exe" --version)) and $out/std-store"
