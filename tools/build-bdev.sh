#!/bin/sh
# tools/build-bdev.sh <blood-bin> <src-dir> <db-dir> <out-bin> [repo-root]
# tools/build-bdev.sh --check [repo-root]
# Stage the minimal bdev workspace from a checkout and build blood-dev with
# <blood-bin> (--dev), or verify that every required member manifest exists.
# Shared by .github/actions/build-bdev and tools/release-tarball-lib.sh so the
# bdev member list is stated once.
# <src-dir> and <db-dir> are work folders that the script fills and clears again. It clears only
# what it made: a folder with its mark in it, or an empty one.
set -eu

bdev_members='std pkg/binfmt pkg/tar apps/bdev'
mark=.build-bdev

check_members() {
    for m in $bdev_members; do
        if [ ! -f "$1/$m/package.blood" ]; then
            printf '%s: %s/package.blood is missing\n' "$0" "$m" >&2
            exit 2
        fi
    done
}

refuse() {
    printf '%s: nothing was cleared: %s\n' "$0" "$1" >&2
    printf '  name a folder that does not exist yet, or one that an earlier run of this script made\n' >&2
    exit 2
}

check_ours() { # work folder
    if [ -L "$1" ]; then refuse "$1 is a link"; fi
    if [ ! -e "$1" ]; then return 0; fi
    if [ ! -d "$1" ]; then refuse "$1 is not a folder"; fi
    if [ -e "$1/.git" ]; then refuse "$1 is a Git checkout"; fi
    if [ -z "$(ls -A "$1")" ]; then return 0; fi
    if [ ! -f "$1/$mark" ]; then refuse "$1 holds files, and this script did not make it"; fi
}

check_src_files() { # staged workspace: nothing but what this script puts there
    if [ ! -d "$1" ]; then return 0; fi
    (cd "$1" && find . -mindepth 1 -maxdepth 2 ! -path './std/*') | while IFS= read -r f; do
        f=${f#./}
        case " $mark workspace.blood pkg apps $bdev_members " in
            *" $f "*) ;;
            *) printf '%s\n' "$f"; break ;;
        esac
    done
}

if [ "${1:-}" = --check ]; then
    if [ $# -gt 2 ]; then
        printf 'usage: %s --check [repo-root]\n' "$0" >&2
        exit 2
    fi
    root=${2:-$(CDPATH='' cd "$(dirname "$0")/.." && pwd)}
    check_members "$root"
    exit 0
fi

if [ $# -lt 4 ] || [ $# -gt 5 ]; then
    printf 'usage: %s <blood-bin> <src-dir> <db-dir> <out-bin> [repo-root]\n' "$0" >&2
    printf '       %s --check [repo-root]\n' "$0" >&2
    exit 2
fi

blood=$1
src=$2
db=$3
out=$4
root=${5:-$(CDPATH='' cd "$(dirname "$0")/.." && pwd)}

check_members "$root"
check_ours "$src"
check_ours "$db"
stray=$(check_src_files "$src")
if [ -n "$stray" ]; then refuse "$src holds $stray, which this script did not put there"; fi
if [ -d "$out" ]; then refuse "$out is a folder, not a program"; fi
rm -rf -- "$src" "$db"
rm -f -- "$out"
mkdir -p "$src" "$db"
: > "$src/$mark"
: > "$db/$mark"
ws_list=
for m in $bdev_members; do
    mkdir -p "$src/$(dirname "$m")"
    cp -R "$root/$m" "$src/$m"
    ws_list="${ws_list:+$ws_list, }\"$m\""
done
printf 'Workspace { members: [%s] }\n' "$ws_list" > "$src/workspace.blood"
(
    cd "$src"
    env -u BLOOD_CPU -u BLOOD_NO_RELR -u BLOOD_NATIVE_TARGET BLOOD_STD_STORE=0 \
        "$blood" --db "$db" build --dev bdev.main -o "$out"
)
chmod 0755 "$out"
