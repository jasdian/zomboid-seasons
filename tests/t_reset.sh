#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")/.."
source tests/lib.sh

REAL_TAR=$(command -v tar)
REAL_DATE=$(command -v date)
REAL_MV=$(command -v mv)
export REAL_TAR REAL_DATE REAL_MV

make_stubs() {
    mkdir -p "$FX/stub-tar" "$FX/stub-df" "$FX/stub-date"
    cat > "$FX/stub-tar/tar" << 'EOF'
#!/usr/bin/env bash
set -euo pipefail
if [ "$1" != -czf ]; then
    exec "$REAL_TAR" "$@"
fi
out=$2
saves=$4
name=${!#}
case $STUB_TAR in
    exit2)
        printf 'half' > "$out"
        exit 2
        ;;
    cut)
        "$REAL_TAR" "$@"
        truncate -s "$(($(stat -c %s "$out") / 2))" "$out"
        ;;
    drop)
        "$REAL_TAR" --exclude=map_1_1.bin "$@"
        ;;
    alter)
        cp -a "$saves" "$STUB_COPY"
        printf 'X' | dd of="$STUB_COPY/$name/map_t.bin" conv=notrunc status=none
        "$REAL_TAR" -czf "$out" -C "$STUB_COPY" -- "$name"
        rm -rf -- "$STUB_COPY"
        ;;
    *)
        exit 99
        ;;
esac
EOF
    printf '%s\n' '#!/usr/bin/env bash' \
        "printf '%s\n' 'Filesystem 1024-blocks Used Available Capacity Mounted' 'stub 100 0 100 0% /'" > "$FX/stub-df/df"
    cat > "$FX/stub-date/date" << 'EOF'
#!/usr/bin/env bash
if [ "$*" = '-u +%Y%m%dT%H%M%SZ' ]; then
    printf '20200101T000000Z\n'
else
    exec "$REAL_DATE" "$@"
fi
EOF
    chmod 0755 "$FX/stub-tar/tar" "$FX/stub-df/df" "$FX/stub-date/date"
}

make_world() {
    mkdir -p "$FX_WORLD/map/sub" "$FX_WORLD/empty"
    head -c 4096 /dev/urandom > "$FX_WORLD/map_t.bin"
    head -c 4096 /dev/urandom > "$FX_WORLD/map/sub/map_1_1.bin"
    printf 'one\n' > "$FX_WORLD/map/with space.bin"
    printf 'two\n' > "$FX_WORLD/map/back\\slash.bin"
    printf 'three\n' > "$FX_WORLD/map/"$'\xc5\x82'.bin
}

use_fixture() {
    FX_PORT=$(free_port)
    make_fixture "$1"
    FX_ARCHIVE=$FX/archive
    FX_SAVES=${FX_WORLD%/*}
    FX_LOCKS=${FX_STATE%/*}
    make_stubs
    make_world
    write_state 3 "$(utc_at '-1 day')"
}

run_reset() {
    T_STATUS=0
    "$T_REPO/scripts/season-reset.sh" "$@" > "$T_ROOT/stdout" 2> "$T_ROOT/stderr" || T_STATUS=$?
}

snapshot() {
    tree_hash "$FX_WORLD"
    cat "$FX_STATE"
    if [ -d "$FX_ARCHIVE" ]; then
        tree_hash "$FX_ARCHIVE"
    fi
}

assert_failed() {
    assert_status "$2"
    assert_text "$T_ROOT/stderr" "season-reset: FAIL step=$1 code=$2: "
    assert_no_text "$T_ROOT/stdout" 'season-reset: OK'
}

assert_unchanged() {
    snapshot > "$T_ROOT/after"
    assert_same "$T_ROOT/before" "$T_ROOT/after"
}

assert_no_archive() {
    assert_no_files "$FX_ARCHIVE"
}

archive_path() {
    sed -n 's/^season-reset: OK season=[0-9]* archive=//p' "$T_ROOT/stdout"
}

steps() {
    sed -n 's/^season-reset: step=\([a-z]*\) .*/\1/p' "$T_ROOT/stdout" | uniq | tr '\n' ' '
}

assert_reset_done() {
    local archive
    assert_status 0
    archive=$(archive_path)
    [ -f "$archive" ] || fail "no archive: $(cat "$T_ROOT/stdout")"
    assert_line "$T_ROOT/stdout" "season-reset: OK season=3 archive=$archive"
    [[ $archive =~ ^"$FX_ARCHIVE/$FX_NAME"-season-03-[0-9]{8}T[0-9]{6}Z\.tar\.gz$ ]] || fail "bad name: $archive"
    (cd "$FX_ARCHIVE" && sha256sum -c --status -- "${archive##*/}.sha256") || fail "the hash file does not pass"
    mkdir "$T_ROOT/restore-${FX##*/}"
    tar -xzf "$archive" -C "$T_ROOT/restore-${FX##*/}"
    tree_hash "$T_ROOT/restore-${FX##*/}/$FX_NAME" > "$T_ROOT/restored"
    assert_same "$T_ROOT/world" "$T_ROOT/restored"
    [ ! -e "$FX_WORLD" ] || fail "the world is still there"
    assert_eq '' "$(ls -A "$FX_SAVES")" "leftover in saves"
    assert_line "$FX_STATE" 'season=4'
    assert_text "$FX_STATE" 'start=20'
    [ ! -e "$FX_STATE.next" ] || fail "state.next is left"
    [ -f "$FX_CACHE/db/$FX_NAME.db" ] || fail "the account db is gone"
    assert_eq '' "$(find "$FX_ARCHIVE" -name '*.partial')" "partial files"
}

case_1() {
    use_fixture c1
    tree_hash "$FX_WORLD" > "$T_ROOT/world"
    run_reset
    assert_reset_done
    assert_eq 'lock preflight stop archive prove commit delete ' "$(steps)" "step order"
    assert_line "$T_ROOT/stdout" 'season-reset: step=stop server was not running; the world is archived as it is on disk'
}

case_2() {
    use_fixture c2
    start_loop
    wait_ready
    tree_hash "$FX_WORLD" > "$T_ROOT/world"
    run_reset
    assert_reset_done
    assert_eq 'lock preflight warn stop archive prove commit delete ' "$(steps)" "step order"
    assert_no_text "$T_ROOT/stdout" 'server was not running'
    assert_line "$FX_CACHE/fake.commands" 'servermsg "Season ends in 0 minutes"'
    assert_line "$FX_CACHE/fake.commands" 'quit'
    assert_text "$FX_CACHE/server-console.txt" 'Saving finish'
    wait_ready
    assert_eq 2 "$(grep -cxF 'run: exec java week=1 mod=off' "$FX/server.out")" "starts of the server"
    stop_loop
}

case_3() {
    local mode code step
    use_fixture c3
    mkdir -p "$FX_ARCHIVE"
    printf 'earlier' > "$FX_ARCHIVE/$FX_NAME-season-02-20200101T000000Z.tar.gz"
    snapshot > "$T_ROOT/before"
    for mode in exit2:5:archive cut:6:prove drop:6:prove alter:6:prove; do
        IFS=: read -r mode code step <<< "$mode"
        STUB_TAR=$mode STUB_COPY=$FX/copy PATH="$FX/stub-tar:$PATH" run_reset
        assert_failed "$step" "$code"
        assert_unchanged
    done
}

case_4() {
    use_fixture c4
    snapshot > "$T_ROOT/before"
    PATH="$FX/stub-df:$PATH" run_reset
    assert_failed preflight 3
    assert_text "$T_ROOT/stderr" 'free space'
    assert_unchanged
    ln -s map_t.bin "$FX_WORLD/link"
    snapshot > "$T_ROOT/before"
    run_reset
    assert_failed preflight 3
    assert_unchanged
    rm -- "$FX_WORLD/link"
    : > "$FX_WORLD/map/"$'a\nb'
    snapshot > "$T_ROOT/before"
    run_reset
    assert_failed preflight 3
    assert_unchanged
    rm -- "$FX_WORLD/map/"$'a\nb'
    mv -- "$FX_WORLD/map_t.bin" "$FX_WORLD/map_t.old"
    snapshot > "$T_ROOT/before"
    run_reset
    assert_failed preflight 3
    assert_text "$T_ROOT/stderr" 'map_t.bin'
    assert_unchanged
    mv -- "$FX_WORLD/map_t.old" "$FX_WORLD/map_t.bin"
    rm -- "$FX_STATE"
    tree_hash "$FX_WORLD" > "$T_ROOT/before"
    run_reset
    assert_failed lock 3
    assert_text "$T_ROOT/stderr" 'state: missing'
    tree_hash "$FX_WORLD" > "$T_ROOT/after"
    assert_same "$T_ROOT/before" "$T_ROOT/after"
    assert_no_archive
}

case_5() {
    use_fixture c5
    snapshot > "$T_ROOT/before"
    exec 8>> "$FX_LOCKS/reset.lock"
    flock -n 8
    run_reset
    exec 8>&-
    assert_failed lock 75
    assert_unchanged
    assert_no_archive
}

case_6() {
    use_fixture c6
    snapshot > "$T_ROOT/before"
    sed -i -e 's/^stop_timeout = .*/stop_timeout = 1/' -e 's/^start_timeout = .*/start_timeout = 1/' "$FX/host.conf"
    exec 8>> "$FX_LOCKS/server.lock"
    flock -n 8
    run_reset --no-warn
    assert_failed stop 4
    run_reset
    assert_failed warn 4
    exec 8>&-
    assert_unchanged
    assert_no_archive
    write_host_conf
    printf 'Saving finish\n' > "$FX_CACHE/server-console.txt"
    : > "$FX_CACHE/fake.no_save"
    start_server
    wait_ready
    run_reset --no-warn
    assert_failed stop 4
    assert_text "$T_ROOT/stderr" 'Saving finish'
    assert_text "$T_ROOT/stderr" 'systemd or the owner starts the old world again'
    assert_unchanged
    assert_no_archive
}

make_leftover() {
    mkdir -p "$FX_SAVES/.$FX_NAME.deleting-$1"
    printf 'old' > "$FX_SAVES/.$FX_NAME.deleting-$1/map_t.bin"
}

make_archive() {
    local base=$FX_NAME-season-02-$1.tar.gz
    mkdir -p "$FX_ARCHIVE"
    printf 'old archive %s' "$1" > "$FX_ARCHIVE/$base"
    (cd "$FX_ARCHIVE" && sha256sum -- "$base") > "$FX_ARCHIVE/$base.sha256"
}

case_7() {
    use_fixture c7
    make_archive 20200101T000000Z
    make_leftover 20200101T000000Z
    make_leftover 20200202T000000Z
    snapshot > "$T_ROOT/before"
    tree_hash "$FX_SAVES" > "$T_ROOT/saves-before"
    run_reset
    assert_failed preflight 3
    assert_text "$T_ROOT/stderr" ".$FX_NAME.deleting-20200202T000000Z"
    make_archive 20200202T000000Z
    printf 'damage' >> "$FX_ARCHIVE/$FX_NAME-season-02-20200202T000000Z.tar.gz"
    run_reset
    assert_failed preflight 3
    tree_hash "$FX_SAVES" > "$T_ROOT/saves-after"
    assert_same "$T_ROOT/saves-before" "$T_ROOT/saves-after"
    make_archive 20200202T000000Z
    tree_hash "$FX_WORLD" > "$T_ROOT/world"
    run_reset
    assert_reset_done
}

case_8() {
    use_fixture c8
    snapshot > "$T_ROOT/before"
    run_reset --if-due
    assert_status 0
    assert_text "$T_ROOT/stdout" 'season-reset: not due: auto_reset is off'
    assert_unchanged
    sed -i 's/^auto_reset=off$/auto_reset=on/' "$FX/config/open.conf"
    run_reset --if-due
    assert_status 0
    assert_text "$T_ROOT/stdout" 'season-reset: not due: season 3 is not over'
    assert_unchanged
    assert_no_archive
    write_state 3 "$(utc_at '-70 days')"
    tree_hash "$FX_WORLD" > "$T_ROOT/world"
    run_reset --if-due
    assert_reset_done
}

case_9() {
    local stale final
    use_fixture c9
    stale=$FX_ARCHIVE/$FX_NAME-season-02-20190101T000000Z.tar.gz.partial
    final=$FX_ARCHIVE/$FX_NAME-season-03-20200101T000000Z.tar.gz
    mkdir -p "$FX_ARCHIVE"
    printf 'stale' > "$stale"
    STUB_TAR=drop PATH="$FX/stub-tar:$PATH" run_reset
    assert_failed prove 6
    assert_no_archive
    printf 'taken' > "$final"
    snapshot > "$T_ROOT/before"
    PATH="$FX/stub-date:$PATH" run_reset
    assert_failed archive 5
    assert_unchanged
    rm -- "$final"
    printf 'stale' > "$stale"
    tree_hash "$FX_WORLD" > "$T_ROOT/world"
    run_reset
    assert_reset_done
    [ ! -e "$stale" ] || fail "the stale partial file is left"
}

case_10() {
    local archive
    use_fixture c10
    mkdir "$FX/stub-mv"
    cat > "$FX/stub-mv/mv" << 'EOF'
#!/usr/bin/env bash
if [[ ${!#} == $STUB_MV ]]; then
    exit 1
fi
exec "$REAL_MV" "$@"
EOF
    chmod 0755 "$FX/stub-mv/mv"
    tree_hash "$FX_WORLD" > "$T_ROOT/world"
    cp "$FX_STATE" "$FX/state.before"
    mkdir "$FX_STATE.next"
    run_reset
    assert_failed commit 1
    tree_hash "$FX_WORLD" > "$T_ROOT/after"
    assert_same "$T_ROOT/world" "$T_ROOT/after"
    rmdir "$FX_STATE.next"
    rm -r -- "$FX_ARCHIVE"
    sleep 1

    STUB_MV='*.deleting-*' PATH="$FX/stub-mv:$PATH" run_reset
    assert_failed commit 1
    tree_hash "$FX_WORLD" > "$T_ROOT/after"
    assert_same "$T_ROOT/world" "$T_ROOT/after"
    assert_same "$FX/state.before" "$FX_STATE"
    [ ! -e "$FX_STATE.next" ] || fail "state.next is left with the world in place"
    archive=$(find "$FX_ARCHIVE" -name '*.tar.gz')
    [ -f "$archive.sha256" ] || fail "the proven archive has no hash file"
    sleep 1

    STUB_MV='*/season.state' PATH="$FX/stub-mv:$PATH" run_reset
    assert_failed commit 1
    [ ! -e "$FX_WORLD" ] || fail "the world is still under its live name"
    assert_line "$FX_STATE.next" 'season=4'
    assert_same "$FX/state.before" "$FX_STATE"
    : > "$FX_CACHE/fake.exit"
    run_pzs run
    assert_status 0
    assert_line "$T_ROOT/stdout" 'run: reset finished (world absent)'
    assert_line "$FX_STATE" 'season=4'
}

case_11() {
    use_fixture c11
    sed -i 's/^auto_reset=off$/auto_reset=on/' "$FX/config/open.conf"
    write_state 3 "$(utc_at '-70 days')"
    head -c 5000 /dev/zero | tr '\0' 'x' > "$FX_CACHE/server-console.txt"
    : > "$FX_CACHE/fake.slow"
    : > "$FX_CACHE/fake.cut_log"
    tree_hash "$FX_WORLD" > "$T_ROOT/world"
    start_server
    sleep 0.5
    run_reset --if-due
    assert_reset_done
    assert_line "$FX_CACHE/fake.commands" 'servermsg "Season ends in 0 minutes"'
}

for number in 1 2 3 4 5 6 7 8 9 10 11; do
    T_CASE="case $number"
    "case_$number"
done
pass 11
