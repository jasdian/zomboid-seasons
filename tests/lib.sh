#!/usr/bin/env bash
set -euo pipefail

T_NAME=$(basename "$0" .sh)
T_CASE=setup
T_REPORTED=0
T_STATUS=0
T_REPO=$PWD
T_ROOT=$(mktemp -d "${PZ_TEST_TMP:-/var/tmp}/pzs-test.XXXXXX")
FX_NAME=zomboid-open
FX_PASSWORD=FixturePassword0001
FX_PORT=27015
T_PIDS=()

t_kill() {
    if kill "$1" 2> /dev/null; then
        wait "$1" 2> /dev/null || :
    fi
}

t_exit() {
    local status=$? pid
    for pid in "${T_PIDS[@]}"; do
        t_kill "$pid"
    done
    if [ -n "$T_ROOT" ]; then
        rm -rf -- "$T_ROOT"
    fi
    if [ "$status" -ne 0 ] && [ "$T_REPORTED" -eq 0 ]; then
        printf '%s: FAIL %s: unexpected exit %s\n' "$T_NAME" "$T_CASE" "$status"
        exit 1
    fi
}
trap t_exit EXIT

fail() {
    T_REPORTED=1
    printf '%s: FAIL %s: %s\n' "$T_NAME" "$T_CASE" "$1"
    exit 1
}

pass() {
    printf '%s: PASS %s cases\n' "$T_NAME" "$1"
}

run_pzs() {
    T_STATUS=0
    "$T_REPO/scripts/pzs" "$@" > "$T_ROOT/stdout" 2> "$T_ROOT/stderr" || T_STATUS=$?
}

assert_status() {
    [ "$T_STATUS" -eq "$1" ] || fail "exit $T_STATUS, want $1: $(cat "$T_ROOT/stderr" "$T_ROOT/stdout")"
}

assert_eq() {
    [ "$1" = "$2" ] || fail "$3: want '$1', got '$2'"
}

assert_line() {
    grep -qxF -- "$2" "$1" || fail "no line '$2' in $1: $(cat "$1")"
}

assert_no_line() {
    if grep -qxF -- "$2" "$1"; then
        fail "unwanted line '$2' in $1"
    fi
}

assert_text() {
    grep -qF -- "$2" "$1" || fail "no text '$2' in $1: $(cat "$1")"
}

assert_no_text() {
    if grep -qF -- "$2" "$1"; then
        fail "unwanted text '$2' in $1"
    fi
}

assert_same() {
    cmp -- "$1" "$2" || fail "files differ: $1 $2"
}

assert_no_files() {
    if [ -d "$1" ]; then
        [ -z "$(ls -A "$1")" ] || fail "files were written in $1: $(ls -A "$1")"
    fi
}

write_host_conf() {
    printf '%s\n' '[host]' "install = $FX_INSTALL" "cachedir = $FX_CACHE" "archive_dir = $FX/archive" \
        'stop_timeout = 10' 'start_timeout = 10' 'warn_seconds = 1' '' \
        '[ini]' "RCONPort = $FX_PORT" "RCONPassword = $FX_PASSWORD" "$@" > "$FX/host.conf"
    chmod 0600 "$FX/host.conf"
}

make_fixture() {
    FX=$T_ROOT/$1
    FX_INSTALL=$FX/install
    FX_CACHE=$FX/cache
    FX_STATE=$FX_CACHE/pzs-state/season.state
    FX_PRESET=$FX_INSTALL/media/lua/shared/Sandbox/Apocalypse.lua
    FX_WORLD=$FX_CACHE/Saves/Multiplayer/$FX_NAME
    FX_LIVE_INI=$FX_CACHE/Server/$FX_NAME.ini
    FX_LIVE_SANDBOX=$FX_CACHE/Server/${FX_NAME}_SandboxVars.lua
    FX_MOD=$FX_INSTALL/media/lua/server/ZomboidSeasons
    export FX_WORLD FX_LIVE_INI FX_LIVE_SANDBOX FX_MOD
    mkdir -p "${FX_PRESET%/*}" "$FX_CACHE/db" "$FX_CACHE/Server" "$FX_INSTALL/jre64/bin"
    printf '#!/usr/bin/env bash\nexec python3 %q "$@"\n' "$T_REPO/tests/fake_rcon.py" > "$FX_INSTALL/jre64/bin/java"
    chmod 0755 "$FX_INSTALL/jre64/bin/java"
    : > "$FX_INSTALL/projectzomboid.jar"
    cp "$T_REPO/tests/fixtures/preset-mini.lua" "$FX_PRESET"
    cp -R "$T_REPO/config" "$FX/config"
    : > "$FX_CACHE/db/$FX_NAME.db"
    write_host_conf "${@:2}"
    export PZ_HOST_CONF=$FX/host.conf
    export PZ_CONF_DIR=$FX/config
}

free_port() {
    python3 -c 'import socket; s = socket.socket(); s.bind(("127.0.0.1", 0)); print(s.getsockname()[1])'
}

lock_status() {
    local status=0
    flock -n -E 75 "$1" true || status=$?
    printf '%s' "$status"
}

tree_hash() {
    (
        cd "$1" || exit 1
        find . -print | LC_ALL=C sort
        find . -type f -print0 | LC_ALL=C sort -z | xargs -0 sha256sum
    )
}

start_server() {
    "$T_REPO/scripts/pzs" run > "$FX/server.out" 2> "$FX/server.err" < /dev/null &
    SERVER_PID=$!
    T_PIDS+=("$SERVER_PID")
}

stop_server() {
    t_kill "$SERVER_PID"
}

server_loop() {
    local child='' status
    trap - EXIT
    trap 'if [ -n "$child" ]; then t_kill "$child"; fi; exit 0' TERM
    while [ ! -e "$FX/stop-loop" ]; do
        "$T_REPO/scripts/pzs" run >> "$FX/server.out" 2>> "$FX/server.err" < /dev/null &
        child=$!
        status=0
        wait "$child" || status=$?
        [ "$status" -ne 78 ] || break
        sleep 2
    done
}

start_loop() {
    server_loop &
    LOOP_PID=$!
    T_PIDS+=("$LOOP_PID")
}

stop_loop() {
    : > "$FX/stop-loop"
    t_kill "$LOOP_PID"
}

wait_ready() {
    local _
    for _ in $(seq 100); do
        run_pzs rcon players
        if [ "$T_STATUS" -eq 0 ]; then
            return 0
        fi
        sleep 0.1
    done
    fail "the server is not ready: $(cat "$T_ROOT/stderr" "$FX/server.out" "$FX/server.err")"
}

utc_at() {
    date -u -d "$1" +%Y-%m-%dT%H:%M:%SZ
}

write_state() {
    mkdir -p "${FX_STATE%/*}"
    printf 'season=%s\nstart=%s\n' "$1" "$2" > "$FX_STATE"
}
