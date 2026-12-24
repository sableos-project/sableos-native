#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 SableOS contributors
# SPDX-License-Identifier: Apache-2.0
#
# apply.sh <android tree> <Marathon-Deckard checkout> [project path]...
#
# Puts Waydroid's Android 17 patches, then Marathon's, on the sources. One of
# Marathon's that needed refitting comes from fitted/ instead, under the same
# name. Each project keeps a list of what it has, so this can be run again; it
# stops at the first patch that does not fit.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
tree=$(cd "$1" && pwd)
marathon=$(cd "$2" && pwd)/image/build
shift 2
waydroid=${WAYDROID_PATCHES:-$tree/vendor/extra/waydroid-patches/base-patches-37}
export GIT_COMMITTER_NAME=SableOS GIT_COMMITTER_EMAIL=noreply@localhost

skipped() {
    local pattern
    while read -r pattern; do
        # shellcheck disable=SC2053 # The list has patterns in it.
        [[ $1 == $pattern ]] && return 0
    done < <(grep -v '^#' "$here/skip.txt" | grep .)
    return 1
}

# Where a directory of Marathon's patches belongs: its name with / as _.
path_of() {
    sed -n "s/^ *\(\[[^ ]*\]=[^ ]* \)*\[$1\]=\([^ ]*\).*/\2/p" "$marathon/scripts/apply-patches.sh"
}

put() {
    local name=$1 file=$2
    grep -qxF "$name" "$have" && return
    if skipped "$name"; then
        return
    fi
    case $name in
    marathon:*-Rename-Waydroid-to-Deckard.patch)
        "$marathon/scripts/rename-waydroid.sh" "$PWD" >/dev/null
        ;;
    *)
        if ! git am -q "$file" >/dev/null 2>&1; then
            git am --abort 2>/dev/null || true
            # With one line of context where three have moved apart.
            if ! git am -q -C1 "$file"; then
                git am --abort || true
                echo "$name does not fit $PWD" >&2
                exit 1
            fi
        fi
        ;;
    esac
    echo "$name" >>"$have"
}

declare -A projects=()
while read -r d; do
    projects[$d]=$(tr / _ <<<"$d")
done < <(cd "$waydroid" && find . -name '*.patch' -printf '%h\n' | sed 's#^\./##' | sort -u)
for d in "$marathon"/patches/*/; do
    key=$(basename "$d")
    path=$(path_of "$key")
    [ -n "$path" ] || { echo "where does $key belong?" >&2; exit 1; }
    projects[$path]=$key
done

for path in $(printf '%s\n' "${!projects[@]}" | sort); do
    [ $# = 0 ] || [[ " $* " == *" $path "* ]] || continue
    key=${projects[$path]}
    if [ ! -d "$tree/$path" ]; then
        echo "-- $path is not in the tree"
        continue
    fi
    cd "$tree/$path"
    have=$(git rev-parse --absolute-git-dir)/sableos-android17
    touch "$have"
    for p in "$waydroid/$path"/*.patch; do
        [ ! -e "$p" ] || put "waydroid:$path/$(basename "$p")" "$p"
    done
    for p in "$here/first/$key"/*.patch; do
        [ ! -e "$p" ] || put "first:$key/$(basename "$p")" "$p"
    done
    for p in "$marathon/patches/$key"/*.patch; do
        [ -e "$p" ] || continue
        name=$key/$(basename "$p")
        fitted=$here/fitted/$name
        [ -e "$fitted" ] && p=$fitted
        put "marathon:$name" "$p"
    done
    echo "ok $path ($(wc -l <"$have"))"
done
