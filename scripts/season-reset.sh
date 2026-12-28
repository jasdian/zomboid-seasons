#!/usr/bin/env bash
# Usage: season-reset.sh [--if-due] [--no-warn]
# Archives the world, proves the archive, then starts the next season.
# Exit codes: 0 done or not due, 1 commit or delete failed, 2 usage, 3 input missing or corrupt,
# 4 the server did not stop, 5 tar or sync failed, 6 the proof failed, 75 a lock is busy.
set -euo pipefail
umask 077
unset TAR_OPTIONS

STEP=lock
REPORTED=0
STOPPED=0
MOVED=0
PARTIAL=''
WORK=''
DUE_ONLY=0
WARN=1

step() {
    STEP=$1
    printf 'season-reset: step=%s %s\n' "$1" "$2"
}

fail() {
    local code=$1 text=$2
    if [ "$STOPPED" -eq 1 ] && [ "$MOVED" -eq 0 ]; then
        text="$text; the server is stopped: systemd or the owner starts the old world again"
    fi
    REPORTED=1
    printf 'season-reset: FAIL step=%s code=%s: %s\n' "$STEP" "$code" "$text" >&2
    exit "$code"
}

on_exit() {
    local status=$?
    if [ -n "$PARTIAL" ] && [ -e "$PARTIAL" ]; then
        if ! rm -f -- "$PARTIAL"; then
            printf 'season-reset: cannot remove %s\n' "$PARTIAL" >&2
        fi
    fi
    if [ -n "$WORK" ]; then
        if ! rm -f -- "$WORK/world.list" || ! rm -f -- "$WORK/archive.list" || ! rmdir -- "$WORK"; then
            printf 'season-reset: cannot remove %s\n' "$WORK" >&2
        fi
    fi
    if [ "$status" -ne 0 ] && [ "$REPORTED" -eq 0 ]; then
        fail "$status" 'unexpected exit'
    fi
}
trap on_exit EXIT
trap 'exit 129' HUP
trap 'exit 130' INT
trap 'exit 143' TERM

for argument in "$@"; do
    case $argument in
        --if-due) DUE_ONLY=1 ;;
        --no-warn) WARN=0 ;;
        *) fail 2 "usage: season-reset.sh [--if-due] [--no-warn]" ;;
    esac
done

if ! REPO=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd); then
    fail 3 'cannot find the repository folder'
fi
PZS=$REPO/scripts/pzs

read_paths() {
    local output key value
    NAME='' SAVES='' WORLD='' ARCHIVE_DIR='' STATE='' STATE_NEXT='' RESET_LOCK='' SERVER_LOCK=''
    CONSOLE_LOG='' WARN_SECONDS='' AUTO_RESET='' SEASON='' SEASON_OVER=''
    if ! output=$("$PZS" paths); then
        fail 3 'pzs paths failed'
    fi
    while IFS='=' read -r key value; do
        case $key in
            NAME | SAVES | WORLD | ARCHIVE_DIR | STATE | STATE_NEXT | RESET_LOCK | SERVER_LOCK | CONSOLE_LOG | \
                WARN_SECONDS | AUTO_RESET | SEASON | SEASON_OVER)
                printf -v "$key" '%s' "$value"
                ;;
        esac
    done <<< "$output"
    for key in NAME SAVES WORLD ARCHIVE_DIR STATE STATE_NEXT RESET_LOCK SERVER_LOCK CONSOLE_LOG WARN_SECONDS \
        AUTO_RESET SEASON SEASON_OVER; do
        if [ -z "${!key}" ]; then
            fail 3 "pzs paths gave no value for $key"
        fi
    done
    if [[ ! $NAME =~ ^[A-Za-z0-9_-]{1,32}$ ]] || [ "$WORLD" != "$SAVES/$NAME" ]; then
        fail 3 "pzs paths gave a bad world path: $WORLD"
    fi
    if [[ ! $SEASON =~ ^[1-9][0-9]{0,3}$ ]] || [[ ! $WARN_SECONDS =~ ^[0-9]{1,9}$ ]]; then
        fail 3 'pzs paths gave a bad number'
    fi
}

server_runs() {
    local status=0
    flock -n -E 75 "$SERVER_LOCK" true || status=$?
    case $status in
        0) RUNS=0 ;;
        75) RUNS=1 ;;
        *) fail 4 "cannot test the lock $SERVER_LOCK" ;;
    esac
}

read_paths
if ! exec 9>> "$RESET_LOCK"; then
    fail 3 "cannot open $RESET_LOCK"
fi
lock_wait=0
if [ "$DUE_ONLY" -eq 1 ]; then
    lock_wait=60
fi
lock_status=0
flock -w "$lock_wait" -E 75 9 || lock_status=$?
if [ "$lock_status" -ne 0 ]; then
    fail "$lock_status" "cannot take $RESET_LOCK; a reset or a server start holds it"
fi
step lock "$RESET_LOCK is held"
read_paths

STEP=preflight
if [ "$DUE_ONLY" -eq 1 ]; then
    if [ "$AUTO_RESET" != on ]; then
        printf 'season-reset: not due: auto_reset is %s\n' "$AUTO_RESET"
        exit 0
    fi
    if [ "$SEASON_OVER" != 1 ]; then
        printf 'season-reset: not due: season %s is not over\n' "$SEASON"
        exit 0
    fi
fi
step preflight "world=$WORLD"
if [ "$SEASON" -ge 9999 ]; then
    fail 3 "season $SEASON has no next season number"
fi

for partial in "$ARCHIVE_DIR/$NAME"-season-*.tar.gz.partial; do
    if [ -e "$partial" ] || [ -L "$partial" ]; then
        if ! rm -f -- "$partial"; then
            fail 3 "cannot remove the old partial file $partial"
        fi
    fi
done

proven_archive() {
    local archive=$1 base=${1##*/} sum listed
    [ -f "$archive" ] && [ -f "$archive.sha256" ] || return 1
    read -r sum listed < "$archive.sha256" || return 1
    [ -n "$sum" ] && [ "$listed" = "$base" ] || return 1
    (cd -- "$ARCHIVE_DIR" && sha256sum -c --status -- "$base.sha256")
}

leftovers=()
for leftover in "$SAVES/.$NAME.deleting-"*; do
    if [ ! -e "$leftover" ] && [ ! -L "$leftover" ]; then
        continue
    fi
    stamp=${leftover#"$SAVES/.$NAME.deleting-"}
    if [[ ! $stamp =~ ^[0-9]{8}T[0-9]{6}Z$ ]] || [ -L "$leftover" ] || [ ! -d "$leftover" ]; then
        fail 3 "unknown leftover, nothing is deleted: $leftover"
    fi
    proven=0
    for archive in "$ARCHIVE_DIR/$NAME"-season-*-"$stamp".tar.gz; do
        if proven_archive "$archive"; then
            proven=1
        fi
    done
    if [ "$proven" -ne 1 ]; then
        fail 3 "leftover without a proven archive, nothing is deleted: $leftover"
    fi
    leftovers+=("$leftover")
done
for leftover in "${leftovers[@]}"; do
    if ! rm -rf -- "$leftover"; then
        fail 3 "cannot remove the leftover $leftover"
    fi
    printf 'season-reset: step=preflight removed the archived leftover %s\n' "$leftover"
done

if [ ! -f "$WORLD/map_t.bin" ]; then
    fail 3 "no world: $WORLD/map_t.bin is missing"
fi
if ! found=$(LC_ALL=C find "$WORLD" \( -type l -o -type p -o -type s -o -type b -o -type c \)); then
    fail 3 "cannot read the world $WORLD"
fi
if [ -n "$found" ]; then
    fail 3 "the world holds a link or a special file: $found"
fi
if ! found=$(LC_ALL=C find "$WORLD" -name '*[[:cntrl:]]*'); then
    fail 3 "cannot read the world $WORLD"
fi
if [ -n "$found" ]; then
    fail 3 "the world holds a name with a control character below $WORLD"
fi

existing=$ARCHIVE_DIR
while [ ! -e "$existing" ]; do
    existing=${existing%/*}
    existing=${existing:-/}
done
if ! size=$(du -sb -- "$WORLD"); then
    fail 3 "cannot measure the world $WORLD"
fi
size=${size%%[!0-9]*}
if ! space=$(df -Pk -- "$existing"); then
    fail 3 "cannot read the free space of $ARCHIVE_DIR"
fi
read -r _ _ _ available _ <<< "${space##*$'\n'}"
if [[ ! $size =~ ^[0-9]+$ ]] || [[ ! $available =~ ^[0-9]+$ ]]; then
    fail 3 "cannot read the free space of $ARCHIVE_DIR"
fi
needed=$((size + size / 10 + 268435456))
if [ $((available * 1024)) -lt "$needed" ]; then
    fail 3 "free space in $ARCHIVE_DIR is $((available * 1024)) bytes, the reset needs $needed"
fi

STEP=warn
server_runs
if [ "$RUNS" -eq 1 ] && [ "$WARN" -eq 1 ]; then
    if ! "$PZS" ready; then
        fail 4 'the server does not answer by RCON'
    fi
    step warn "the server restarts for a new season in $WARN_SECONDS seconds"
    if ! "$PZS" rcon "servermsg \"Season ends in $((WARN_SECONDS / 60)) minutes\""; then
        fail 4 'cannot warn the players by RCON'
    fi
    if ! sleep "$WARN_SECONDS" 9>&-; then
        fail 4 'the warning time was cut short'
    fi
fi

STEP=stop
log_size=0
if [ -e "$CONSOLE_LOG" ]; then
    if ! log_size=$(stat -c %s -- "$CONSOLE_LOG"); then
        fail 4 "cannot read $CONSOLE_LOG"
    fi
fi
server_runs
ran=$RUNS
if ! "$PZS" stop; then
    fail 4 'pzs stop failed; check if the server still runs'
fi
server_runs
if [ "$RUNS" -ne 0 ]; then
    fail 4 "the server still holds $SERVER_LOCK"
fi
if [ "$ran" -eq 1 ]; then
    STOPPED=1
    if ! new_size=$(stat -c %s -- "$CONSOLE_LOG"); then
        fail 4 "cannot read $CONSOLE_LOG"
    fi
    if [ "$new_size" -lt "$log_size" ]; then
        log_size=0
    fi
    if ! tail -c "+$((log_size + 1))" -- "$CONSOLE_LOG" | grep -cF 'Saving finish' > /dev/null; then
        fail 4 "no 'Saving finish' in $CONSOLE_LOG after the stop"
    fi
    step stop 'the server saved the world and stopped'
else
    step stop 'server was not running; the world is archived as it is on disk'
fi

STEP=archive
if ! stamp=$(date -u +%Y%m%dT%H%M%SZ) || [[ ! $stamp =~ ^[0-9]{8}T[0-9]{6}Z$ ]]; then
    fail 5 'cannot read the clock'
fi
printf -v number '%02d' "$SEASON"
final=$ARCHIVE_DIR/$NAME-season-$number-$stamp.tar.gz
trash=$SAVES/.$NAME.deleting-$stamp
for taken in "$final" "$final.sha256" "$final.partial" "$trash"; do
    if [ -e "$taken" ] || [ -L "$taken" ]; then
        fail 5 "the name exists already: $taken"
    fi
done
step archive "$final"
if ! mkdir -p -- "$ARCHIVE_DIR"; then
    fail 5 "cannot make the folder $ARCHIVE_DIR"
fi
PARTIAL=$final.partial
if ! tar -czf "$PARTIAL" -C "$SAVES" -- "$NAME"; then
    fail 5 'tar failed; the world is kept'
fi
if ! sync -- "$PARTIAL"; then
    fail 5 'sync of the archive failed; the world is kept'
fi

step prove "$PARTIAL"
if ! gzip -t -- "$PARTIAL"; then
    fail 6 'the gzip test failed; the world is kept'
fi
if ! WORK=$(mktemp -d); then
    fail 6 'cannot make a work folder'
fi
if ! (cd -- "$SAVES" && LC_ALL=C find "./$NAME" -print | sed 's#^\./##' | LC_ALL=C sort) > "$WORK/world.list"; then
    fail 6 'cannot list the world; the world is kept'
fi
if ! LC_ALL=C tar --quoting-style=literal -tzf "$PARTIAL" | sed 's#/$##' | LC_ALL=C sort > "$WORK/archive.list"; then
    fail 6 'cannot list the archive; the world is kept'
fi
if ! cmp -s -- "$WORK/world.list" "$WORK/archive.list"; then
    fail 6 'the member list of the archive differs from the world; the world is kept'
fi
if ! tar -dzf "$PARTIAL" -C "$SAVES" >&2; then
    fail 6 'the archive content differs from the world; the world is kept'
fi
if ! mv -T -- "$PARTIAL" "$final"; then
    fail 5 'cannot rename the partial archive; the world is kept'
fi
PARTIAL=''
if ! (cd -- "$ARCHIVE_DIR" && sha256sum -- "${final##*/}") > "$final.sha256"; then
    if ! rm -f -- "$final.sha256"; then
        printf 'season-reset: cannot remove %s\n' "$final.sha256" >&2
    fi
    fail 5 "cannot write the hash file; the world is kept, the archive stays: $final"
fi
if ! sync -f -- "$ARCHIVE_DIR"; then
    fail 5 'sync of the archive folder failed; the world is kept'
fi

step commit "season $SEASON -> $((SEASON + 1))"
if ! start=$(date -u +%Y-%m-%dT%H:%M:%SZ) || ! printf 'season=%s\nstart=%s\n' "$((SEASON + 1))" "$start" > "$STATE_NEXT" \
    || ! sync -- "$STATE_NEXT"; then
    if ! rm -f -- "$STATE_NEXT"; then
        printf 'season-reset: cannot remove %s\n' "$STATE_NEXT" >&2
    fi
    fail 1 "cannot write $STATE_NEXT; the world is kept"
fi
if ! mv -T -- "$WORLD" "$trash"; then
    if ! rm -f -- "$STATE_NEXT"; then
        printf 'season-reset: cannot remove %s\n' "$STATE_NEXT" >&2
    fi
    fail 1 "cannot rename $WORLD; the world is kept"
fi
MOVED=1
if ! mv -T -- "$STATE_NEXT" "$STATE"; then
    fail 1 'cannot write the new state; the next pzs run finishes the reset'
fi
if ! sync -f -- "$STATE"; then
    fail 1 "sync of the state failed; the next reset removes $trash"
fi

step delete "$trash"
if ! rm -rf -- "$trash"; then
    fail 1 "the season is reset, but $trash is not removed; the next reset removes it"
fi
printf 'season-reset: OK season=%s archive=%s\n' "$SEASON" "$final"
