#!/bin/bash
# apply-cohesity-overlay.sh
#
# Overlay rear's Cohesity backends (BACKUP=NBU and BACKUP=COH) onto an
# already-installed rear (e.g. a distro rear RPM), without touching the
# RPM itself. Every change these backends make lives in plain data/shell
# files, never in rear's core engine, so this is safe as a pure
# file-level overlay:
#
#   - usr/share/rear/{prep,rescue,verify,restore,finalize}/NBU/   (NBU scripts)
#   - usr/share/rear/{build,prep,rescue,verify,restore,finalize}/COH/   (COH scripts)
#   - usr/share/rear/skel/{NBU,COH}/                              (rescue skeletons)
#   - usr/share/rear/conf/default.conf                            (BACKUP=NBU and BACKUP=COH blocks only)
#   - doc/user-guide/20-Cohesity-NBU.md, 19-Cohesity-COH.md        (reference docs, copied as-is)
#
# The NBU backend's upstream history also deletes/renames some of its own
# files (old xinetd-only prep script, old destination/PIT scripts, some
# skel placeholders), so a plain "copy new/changed files over" would
# leave stale files behind. Instead this script wipes each backend-owned
# path and recreates it from SOURCE_TREE, and only touches the
# self-contained BACKUP=NBU/BACKUP=COH blocks inside default.conf (every
# other backend's defaults in that file are left untouched).
#
# Usage:
#   ./apply-cohesity-overlay.sh [-y|--yes] [SOURCE_TREE] [TARGET_ROOT]
#   ./apply-cohesity-overlay.sh --revert [-y|--yes] BACKUP_TAR [TARGET_ROOT]
#
#   SOURCE_TREE  Checkout (or extracted tarball) carrying the NBU/COH
#                backends, e.g. /root/rear. Default: ./source next to
#                this script, falling back to /root/rear.
#   TARGET_ROOT  The installed rear's share root (contains conf/default.conf,
#                prep/, verify/, ...). Default: auto-detected via the
#                installed rear RPM, falling back to /usr/share/rear.
#   -y, --yes    Skip the confirmation prompt.
#
# Every run (apply or revert) prints the paths it resolved and asks for
# confirmation before touching anything, unless -y/--yes is given.
#
# A timestamped backup tarball of everything about to be touched is
# written to ./backups next to this script before any change, with a
# manifest recording which paths existed beforehand. Revert that exact
# change with:
#   ./apply-cohesity-overlay.sh --revert ./backups/overlay-backup_<timestamp>.tar.gz [TARGET_ROOT]

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
BACKUP_DIR="$SCRIPT_DIR/backups"

# --- backends this package carries, and the stage directories each owns ---
BACKENDS=( NBU COH )
NBU_DIRS=( prep/NBU rescue/NBU verify/NBU restore/NBU finalize/NBU skel/NBU )
COH_DIRS=( build/COH prep/COH rescue/COH verify/COH restore/COH finalize/COH skel/COH )
DOC_ITEMS=( doc/user-guide/20-Cohesity-NBU.md doc/user-guide/19-Cohesity-COH.md )

# --- every path these backends own, relative to TARGET_ROOT/SOURCE_SHARE,
#     used for the backup/revert manifest ---
BACKEND_ITEMS=( "${NBU_DIRS[@]}" "${COH_DIRS[@]}" conf/default.conf "${DOC_ITEMS[@]}" )

confirm() {
    local prompt="$1"
    if [[ "$ASSUME_YES" == "yes" ]] ; then
        return 0
    fi
    read -r -p "$prompt [y/N] " reply
    [[ "$reply" =~ ^[Yy]$ ]] || { echo "Aborted." ; exit 1 ; }
}

detect_target_root() {
    local target="$1"
    if [[ -z "$target" ]]; then
        if command -v rpm >/dev/null 2>&1 && rpm -q rear >/dev/null 2>&1 ; then
            target=$( rpm -ql rear | grep -m1 '/conf/default\.conf$' | xargs dirname 2>/dev/null | xargs dirname 2>/dev/null || true )
        fi
        target="${target:-/usr/share/rear}"
    fi
    test -f "$target/conf/default.conf" || { echo "ERROR: $target/conf/default.conf not found. Pass TARGET_ROOT explicitly." >&2; exit 1; }
    echo "$target"
}

# --- back up every BACKEND_ITEM that currently exists under TARGET_ROOT,
#     plus a manifest recording which ones existed, so a revert knows
#     what to restore vs. what to delete (anything absent before the
#     overlay) ---
backup_target() {
    local target_root="$1"
    mkdir -p "$BACKUP_DIR"
    local stamp tmp_stage backup_tar
    stamp=$(date +%Y%m%d_%H%M%S)
    tmp_stage=$(mktemp -d)
    backup_tar="$BACKUP_DIR/overlay-backup_${stamp}.tar.gz"

    : > "$tmp_stage/MANIFEST.txt"
    local item
    for item in "${BACKEND_ITEMS[@]}" ; do
        if [[ -e "$target_root/$item" ]] ; then
            echo "EXISTS $item" >> "$tmp_stage/MANIFEST.txt"
            mkdir -p "$tmp_stage/payload/$(dirname "$item")"
            cp -a "$target_root/$item" "$tmp_stage/payload/$item"
        else
            echo "ABSENT $item" >> "$tmp_stage/MANIFEST.txt"
        fi
    done

    tar -czf "$backup_tar" -C "$tmp_stage" MANIFEST.txt payload 2>/dev/null \
        || tar -czf "$backup_tar" -C "$tmp_stage" MANIFEST.txt  # payload may be absent if nothing existed yet
    rm -rf "$tmp_stage"
    echo "$backup_tar"
}

# --- apply mode ---
do_apply() {
    local source_tree="$1" target_root="$2"

    if [[ -z "$source_tree" ]]; then
        if [[ -f "$SCRIPT_DIR/source/usr/share/rear/conf/default.conf" ]] ; then
            source_tree="$SCRIPT_DIR/source"
        elif [[ -f /root/rear/usr/share/rear/conf/default.conf ]] ; then
            source_tree=/root/rear
        else
            echo "ERROR: no SOURCE_TREE given, and neither $SCRIPT_DIR/source nor /root/rear is a usable source tree. Pass it explicitly." >&2
            exit 1
        fi
    fi
    local source_share="$source_tree/usr/share/rear"
    test -f "$source_share/conf/default.conf" || { echo "ERROR: $source_share/conf/default.conf not found. Is SOURCE_TREE a rear checkout?" >&2; exit 1; }

    target_root=$(detect_target_root "$target_root")

    echo "Source tree:  $source_share"
    echo "Target root:  $target_root"
    confirm "Overlay the ${BACKENDS[*]} backends from the source tree above onto the target root above?"

    local backup_tar
    backup_tar=$(backup_target "$target_root")
    echo "Backup of current state: $backup_tar"

    local dirs=( "${NBU_DIRS[@]}" "${COH_DIRS[@]}" )
    local d
    for d in "${dirs[@]}" ; do
        echo "Replacing $target_root/$d ..."
        rm -rf "$target_root/$d"
        if [[ -d "$source_share/$d" ]] ; then
            mkdir -p "$(dirname "$target_root/$d")"
            cp -a --no-preserve=ownership "$source_share/$d" "$target_root/$d"
        fi
        # else: the backend removed this directory entirely -- leaving it
        # deleted on the target is correct.
    done

    local backend
    for backend in "${BACKENDS[@]}" ; do
        splice_backend_block "$backend" "$source_share/conf/default.conf" "$target_root/conf/default.conf"
    done

    local doc_item
    for doc_item in "${DOC_ITEMS[@]}" ; do
        if [[ -f "$source_tree/$doc_item" ]] ; then
            echo "Copying $doc_item ..."
            mkdir -p "$target_root/$(dirname "$doc_item")"
            cp -a --no-preserve=ownership "$source_tree/$doc_item" "$target_root/$doc_item"
        fi
    done

    echo
    echo "Done. Backup of the previous state: $backup_tar"
    echo "Revert with: $0 --revert $backup_tar $target_root"
    echo "Verify with: diff -ru $source_share $target_root (expect no NBU/COH-related diffs)"
}

# --- splice just the BACKUP=<backend> block in default.conf, leave every other backend alone ---
splice_backend_block() {
    local backend="$1" new_conf="$2" old_conf="$3"
    local tmp_conf
    tmp_conf=$(mktemp)

    local new_anchor new_start new_end
    new_anchor=$(grep -n -m1 "^# BACKUP=${backend} " "$new_conf" | cut -d: -f1)
    test -n "$new_anchor" || { echo "ERROR: no BACKUP=${backend} block found in $new_conf." >&2; exit 1; }
    new_start=$(( new_anchor - 1 ))
    new_end=$(awk -v s="$new_anchor" 'NR>s && $0=="####"{print NR; exit}' "$new_conf")
    test -n "$new_end" || { echo "ERROR: could not find closing #### for the new BACKUP=${backend} block." >&2; exit 1; }

    local old_anchor old_start old_end
    old_anchor=$(grep -n -m1 "^# BACKUP=${backend} " "$old_conf" | cut -d: -f1 || true)

    if [[ -n "$old_anchor" ]] ; then
        old_start=$(( old_anchor - 1 ))
        old_end=$(awk -v s="$old_anchor" 'NR>s && $0=="####"{print NR; exit}' "$old_conf")
        # old style blocks have no closing ####, they end before the "##" line of the next backend block
        local next_anchor
        next_anchor=$(awk -v s="$old_anchor" 'NR>s && /^# BACKUP=/{print NR; exit}' "$old_conf")
        if [[ -n "$next_anchor" ]] && { [[ -z "$old_end" ]] || (( old_end > next_anchor )) ; } ; then
            old_end=$(( next_anchor - 2 ))
            [[ -z "$(sed -n "${old_end}p" "$old_conf")" ]] && old_end=$(( old_end - 1 ))
        fi
        test -n "$old_end" || { echo "ERROR: could not find the end of the existing BACKUP=${backend} block." >&2; exit 1; }

        echo "Replacing existing BACKUP=${backend} block in default.conf (lines $old_start-$old_end) ..."
        { sed -n "1,$(( old_start - 1 ))p" "$old_conf"
          sed -n "${new_start},${new_end}p" "$new_conf"
          sed -n "$(( old_end + 1 )),\$p" "$old_conf"
        } > "$tmp_conf"
    else
        echo "No existing BACKUP=${backend} block found in target default.conf, appending a new one ..."
        { cat "$old_conf"
          echo
          sed -n "${new_start},${new_end}p" "$new_conf"
        } > "$tmp_conf"
    fi

    # write into the existing file so its mode, owner and SELinux label stay
    cat "$tmp_conf" > "$old_conf"
    rm -f "$tmp_conf"
}

# --- revert mode: restore exactly what backup_target recorded ---
do_revert() {
    local backup_tar="$1" target_root="$2"

    test -f "$backup_tar" || { echo "ERROR: backup tarball $backup_tar not found." >&2; exit 1; }
    target_root=$(detect_target_root "$target_root")

    local tmp_stage
    tmp_stage=$(mktemp -d)
    tar -xzf "$backup_tar" -C "$tmp_stage"
    test -f "$tmp_stage/MANIFEST.txt" || { echo "ERROR: $backup_tar has no MANIFEST.txt, not a backup made by this script." >&2; exit 1; }

    echo "Backup tarball: $backup_tar"
    echo "Target root:    $target_root"
    echo "This will restore the following paths under the target root to their pre-overlay state:"
    sed 's/^/  /' "$tmp_stage/MANIFEST.txt"
    confirm "Proceed with revert?"

    while read -r state item ; do
        [[ -z "$item" ]] && continue
        if [[ "$state" == "EXISTS" ]] ; then
            echo "Restoring $target_root/$item ..."
            rm -rf "$target_root/$item"
            mkdir -p "$(dirname "$target_root/$item")"
            cp -a "$tmp_stage/payload/$item" "$target_root/$item"
        else
            echo "Removing $target_root/$item (did not exist before the overlay) ..."
            rm -rf "$target_root/$item"
            rmdir -p --ignore-fail-on-non-empty "$(dirname "$target_root/$item")" 2>/dev/null || true
        fi
    done < "$tmp_stage/MANIFEST.txt"

    rm -rf "$tmp_stage"
    echo
    echo "Revert complete."
}

# --- argument parsing ---
MODE="apply"
ASSUME_YES="no"
ARGS=()
for arg in "$@" ; do
    case "$arg" in
        --revert) MODE="revert" ;;
        -y|--yes) ASSUME_YES="yes" ;;
        *) ARGS+=( "$arg" ) ;;
    esac
done

if [[ "$MODE" == "revert" ]] ; then
    do_revert "${ARGS[0]:-}" "${ARGS[1]:-}"
else
    do_apply "${ARGS[0]:-}" "${ARGS[1]:-}"
fi
