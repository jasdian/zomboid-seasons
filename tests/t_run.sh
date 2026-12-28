#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")/.."
source tests/lib.sh

MOD_NAMES=(Main.lua Config.lua KillTracker.lua)

use_fixture() {
    FX_PORT=$(free_port)
    make_fixture "$1"
}

host_set() {
    sed -i "/^$1 = /d; s/^\[host\]\$/[host]\n$1 = $2/" "$FX/host.conf"
}

live_hashes() {
    sha256sum "$FX_LIVE_INI" "$FX_LIVE_SANDBOX"
}

assert_lock() {
    assert_eq "$2" "$(lock_status "$FX_CACHE/pzs-state/$1")" "$1 $3"
}

assert_refused() {
    run_pzs run "${@:2}"
    assert_status 78
    assert_text "$T_ROOT/stderr" "run: refused: $1"
}

assert_started() {
    run_pzs run "$@"
    assert_status 0
    assert_text "$T_ROOT/stdout" 'run: exec java week='
}

make_world() {
    mkdir -p "$FX_WORLD"
    : > "$FX_WORLD/map_t.bin"
}

count_changes() {
    grep -c '^tick: change ' "$T_ROOT/stdout" || [ "$?" -eq 1 ]
}

case_1() {
    use_fixture c1
    host_set java_opts '-Da=1 -Db=2'
    host_set bind_ip 127.0.0.1
    host_set xmx 2g
    tree_hash "$FX" > "$T_ROOT/before"
    run_pzs run --print
    assert_status 0
    printf '%s\n' "$FX_INSTALL/jre64/bin/java" -cp './:./projectzomboid.jar' -Djava.awt.headless=true \
        --enable-native-access=ALL-UNNAMED --add-exports=java.base/jdk.internal.misc=ALL-UNNAMED -XX:+UseZGC \
        -Dzomboid.znetlog=1 -Djava.library.path=./:./natives/ -XX:-OmitStackTraceInFastThrow \
        -Djava.security.egd=file:/dev/urandom -Xms2g -Xmx2g -XX:+ExitOnOutOfMemoryError -Dzomboid.steam=1 -Drconlo \
        -Da=1 -Db=2 zombie/network/GameServer "-cachedir=$FX_CACHE" -servername "$FX_NAME" -ip 127.0.0.1 \
        "LD_LIBRARY_PATH=$FX_INSTALL/natives:$FX_INSTALL/jre64/lib" > "$T_ROOT/want"
    assert_same "$T_ROOT/want" "$T_ROOT/stdout"
    assert_no_text "$T_ROOT/stdout" "$FX_PASSWORD"
    tree_hash "$FX" > "$T_ROOT/after"
    assert_same "$T_ROOT/before" "$T_ROOT/after"
}

case_2() {
    use_fixture c2
    export JAVA_TOOL_OPTIONS=-Dfake=1
    start_server
    unset JAVA_TOOL_OPTIONS
    wait_ready
    assert_line "$FX/server.out" 'run: exec java week=1 mod=off'
    assert_text "$FX/server.out" 'run: new season state season=1 start=20'
    assert_line "$FX_LIVE_INI" 'Open=true'
    assert_line "$FX_LIVE_INI" 'Password='
    assert_line "$FX_LIVE_INI" 'FakeExtraKey=1'
    assert_eq 600 "$(stat -c %a "$FX_LIVE_INI")" "live ini mode"
    assert_line "$FX_LIVE_SANDBOX" '    VERSION = 6,'
    assert_line "$FX_CACHE/fake.env" "cwd=$FX_INSTALL"
    assert_line "$FX_CACHE/fake.env" "LD_LIBRARY_PATH=$FX_INSTALL/natives:$FX_INSTALL/jre64/lib"
    assert_line "$FX_CACHE/fake.env" 'LD_PRELOAD=libjsig.so'
    assert_line "$FX_CACHE/fake.env" 'JAVA_TOOL_OPTIONS=absent'
    assert_no_text "$FX_CACHE/fake.argv" "$FX_PASSWORD"
    assert_no_text "$FX/server.out" "$FX_PASSWORD"
    assert_lock server.lock 75 "while java lives"
    assert_lock reset.lock 0 "while java lives"
    stop_server
    assert_lock server.lock 0 "after java ends"
}

case_3() {
    use_fixture c3
    mkdir -p "$FX_CACHE/pzs-state"
    flock "$FX_CACHE/pzs-state/server.lock" sleep 0.7 &
    sleep 0.2
    start_server
    wait_ready
    live_hashes > "$T_ROOT/before"
    sed -i 's/^MaxPlayers=16$/MaxPlayers=8/' "$FX/config/server.ini"
    sed -i 's/^mod=off$/mod=on/' "$FX/config/open.conf"
    run_pzs run
    assert_status 75
    assert_line "$T_ROOT/stderr" 'run: refused: server.lock is held; a server already runs'
    live_hashes > "$T_ROOT/after"
    assert_same "$T_ROOT/before" "$T_ROOT/after"
    [ ! -e "$FX_MOD" ] || fail "a refused run wrote the mod folder"
    stop_server
}

case_4() {
    use_fixture c4
    : > "$FX_CACHE/fake.exit"
    write_state 1 2027-01-02T03:04:05Z
    cp "$FX_STATE" "$FX/old"
    printf 'season=2\nstart=2027-03-04T05:06:07Z\n' > "$FX_STATE.next"
    cp "$FX_STATE.next" "$FX/new"
    make_world
    assert_started
    assert_line "$T_ROOT/stdout" 'run: reset undone (world present)'
    assert_same "$FX/old" "$FX_STATE"
    [ ! -e "$FX_STATE.next" ] || fail "state.next stayed after the undo"

    rm -rf -- "${FX_WORLD:?}"
    cp "$FX/new" "$FX_STATE.next"
    assert_started
    assert_line "$T_ROOT/stdout" 'run: reset finished (world absent)'
    assert_same "$FX/new" "$FX_STATE"
    [ ! -e "$FX_STATE.next" ] || fail "state.next stayed after the finish"
}

case_5() {
    use_fixture c5
    : > "$FX_CACHE/fake.exit"
    rm -- "$FX_CACHE/db/$FX_NAME.db"
    assert_refused 'no account db; do the first start by hand: pzs run --first-start'
    [ ! -e "$FX_LIVE_INI" ] || fail "a refused run wrote the live ini"
    [ ! -e "$FX_STATE" ] || fail "a refused run wrote the state"
    assert_started --first-start
    assert_line "$T_ROOT/stdout" 'run: exec java week=1 mod=off'
}

case_6() {
    use_fixture c6
    : > "$FX_CACHE/fake.exit"
    make_world
    printf 'SandboxVars = {\n    VERSION = 6,\n    Marker = 1,\n}\n' > "$FX_LIVE_SANDBOX"
    cp "$FX_LIVE_SANDBOX" "$FX/kept"
    assert_started
    assert_line "$T_ROOT/stdout" "run: WARN sandbox kept as is: state: missing: $FX_STATE"
    assert_line "$T_ROOT/stdout" 'run: exec java week=unknown mod=off'
    assert_same "$FX/kept" "$FX_LIVE_SANDBOX"
    [ ! -e "$FX_STATE" ] || fail "a state was made for an existing world"
    rm -- "$FX_LIVE_SANDBOX"
    assert_refused 'state: missing'

    rm -rf -- "${FX_WORLD:?}"
    sed -i 's/Version = 6,/Version = 7,/' "$FX_PRESET"
    assert_refused "preset head not supported: $FX_PRESET"

    use_fixture c6open
    sed -i 's/^Open=true$/Open=false/' "$FX/config/server.ini"
    assert_refused 'ini must hold Open=true and an empty Password='
    [ ! -e "$FX_LIVE_INI" ] || fail "a refused run wrote the live ini"
    write_host_conf 'Open = false'
    assert_refused 'key not allowed in host.conf: Open'
}

assert_check_fails() {
    run_pzs check --live
    assert_status 1
    assert_text "$T_ROOT/stdout" "$1"
}

case_7() {
    local name
    use_fixture c7
    : > "$FX_CACHE/fake.exit"
    sed -i 's/^mod=off$/mod=on/' "$FX/config/open.conf"
    assert_started
    for name in "${MOD_NAMES[@]}"; do
        assert_same "$T_REPO/mod/ZomboidSeasons/media/lua/server/ZomboidSeasons/$name" "$FX_MOD/$name"
    done
    assert_line "$FX_LIVE_INI" 'DoLuaChecksum=false'
    run_pzs check --live
    assert_status 0
    assert_line "$T_ROOT/stdout" 'check: OK live matches week 1'
    rm -- "$FX_MOD/Main.lua"
    assert_check_fails 'check: FAIL mod folder'

    sed -i 's/^mod=on$/mod=off/' "$FX/config/open.conf"
    assert_check_fails 'check: FAIL mod folder'
    assert_check_fails 'check: DIFF DoLuaChecksum: false -> true'
    assert_started
    [ ! -e "$FX_MOD" ] || fail "mod=off left the mod folder"
    assert_line "$FX_LIVE_INI" 'DoLuaChecksum=true'

    make_world
    : > "$FX_WORLD/map_sand.bin"
    assert_check_fails 'check: FAIL '
    assert_text "$T_ROOT/stdout" 'map_sand.bin'
    rm -- "$FX_WORLD/map_sand.bin"
    sed -i 's/^Password=$/Password=hunter2secret/' "$FX_LIVE_INI"
    assert_check_fails 'check: FAIL '
    assert_no_text "$T_ROOT/stdout" 'hunter2secret'

    mkdir -p "$FX_MOD"
    : > "$FX_MOD/Other.lua"
    assert_refused "unknown files in $FX_MOD; move the folder away"
    [ -e "$FX_MOD/Other.lua" ] || fail "a stray file was removed"
}

case_8() {
    local client
    use_fixture c8
    host_set stop_timeout 2
    start_server
    wait_ready
    run_pzs rcon players
    assert_status 0
    assert_line "$T_ROOT/stdout" 'Players connected (0): '
    assert_line "$T_ROOT/stdout" '-end of list-'

    write_host_conf
    sed -i 's/^RCONPassword = .*/RCONPassword = WrongPassword00001/' "$FX/host.conf"
    run_pzs rcon players
    assert_status 4
    assert_no_text "$T_ROOT/stderr" 'WrongPassword00001'
    write_host_conf
    host_set stop_timeout 2

    : > "$FX_CACHE/fake.keep_open"
    "$T_REPO/scripts/pzs" rcon players > "$FX/client.out" 2> "$FX/client.err" &
    client=$!
    T_PIDS+=("$client")
    sleep 0.5
    tr '\0' ' ' < "/proc/$client/cmdline" > "$FX/cmdline"
    assert_text "$FX/cmdline" 'rcon players'
    assert_no_text "$FX/cmdline" "$FX_PASSWORD"
    wait "$client" || fail "rcon failed on an open connection: $(cat "$FX/client.err")"
    assert_line "$FX/client.out" '-end of list-'
    rm -- "$FX_CACHE/fake.keep_open"

    : > "$FX_CACHE/fake.refuse_quit"
    run_pzs stop
    assert_status 4
    assert_line "$T_ROOT/stderr" 'stop: FAIL server.lock still held'
    rm -- "$FX_CACHE/fake.refuse_quit"
    run_pzs stop
    assert_status 0
    assert_line "$T_ROOT/stdout" 'stop: stopped'
    assert_line "$FX_CACHE/server-console.txt" 'Saving finish'
    wait "$SERVER_PID" || fail "the fake server did not exit 0"
    run_pzs stop
    assert_status 0
    assert_line "$T_ROOT/stdout" 'stop: not running'
    run_pzs rcon players
    assert_status 4
}

case_9() {
    use_fixture c9
    write_state 1 "$(utc_at '-1 hour')"
    start_loop
    wait_ready
    write_state 1 "$(utc_at '-29 days')"
    cp "$FX_STATE" "$FX/state.before"
    live_hashes > "$T_ROOT/before"
    run_pzs tick --dry-run
    assert_status 0
    assert_eq 3 "$(count_changes)" "dry-run change lines"
    assert_line "$T_ROOT/stdout" 'tick: change ZombieConfig.RespawnHours: 0.0 -> 336.0'
    assert_line "$T_ROOT/stdout" 'tick: dry-run, nothing done'
    live_hashes > "$T_ROOT/after"
    assert_same "$T_ROOT/before" "$T_ROOT/after"
    assert_same "$FX/state.before" "$FX_STATE"
    assert_no_text "$FX_CACHE/fake.commands" 'servermsg'
    run_pzs check --live
    assert_status 1
    assert_line "$T_ROOT/stdout" 'check: DIFF ZombieConfig.RespawnHours: 0.0 -> 336.0'

    run_pzs tick
    assert_status 0
    assert_eq 'tick: restarted' "$(tail -n 1 "$T_ROOT/stdout")" "last line of tick"
    assert_line "$FX_CACHE/fake.commands" 'servermsg "Server restarts in 0 minutes: settings change"'
    assert_eq 1 "$(grep -cx quit "$FX_CACHE/fake.commands")" "one restart"
    run_pzs tick
    assert_status 0
    assert_line "$T_ROOT/stdout" 'tick: week=5 no change'
    run_pzs check --live
    assert_status 0
    assert_line "$T_ROOT/stdout" 'check: OK live matches week 5'

    sed -i 's/^RCONPassword = .*/RCONPassword = OtherPassword00001/' "$FX/host.conf"
    run_pzs check --live
    assert_status 1
    assert_line "$T_ROOT/stdout" 'check: DIFF RCONPassword: differs'
    assert_no_text "$T_ROOT/stdout" "$FX_PASSWORD"
    assert_no_text "$T_ROOT/stdout" 'OtherPassword00001'
    run_pzs tick --dry-run
    assert_line "$T_ROOT/stdout" 'tick: change RCONPassword: differs'
    assert_no_text "$T_ROOT/stdout" "$FX_PASSWORD"
    assert_no_text "$T_ROOT/stdout" 'OtherPassword00001'
    write_host_conf

    sed -i '/^SleepAllowed=/d' "$FX_LIVE_INI"
    run_pzs tick
    assert_status 1
    assert_line "$T_ROOT/stdout" 'tick: key not known to the game: SleepAllowed'
    assert_eq 1 "$(grep -cx quit "$FX_CACHE/fake.commands")" "no restart for an unknown key"

    stop_loop
    run_pzs tick
    assert_status 0
    assert_line "$T_ROOT/stdout" 'tick: server not running; the next start applies week 5'
}

write_launcher() {
    printf '{"mainClass": "%s", "classpath": ["java/.", "java/projectzomboid.jar"], "vmArgs": [%s]}\n' "$1" \
        '"-Djava.awt.headless=true", "-Xmx8g", "-Dzomboid.steam=1", "-Djava.library.path=linux64/", "-XX:+UseZGC"' \
        > "$FX_INSTALL/ProjectZomboid64.json"
}

case_10() {
    use_fixture c10
    write_launcher zombie/network/GameServer
    rm -- "$FX_INSTALL/projectzomboid.jar"
    assert_refused "game file missing: $FX_INSTALL/java/projectzomboid.jar"
    mkdir "$FX_INSTALL/java"
    : > "$FX_INSTALL/java/projectzomboid.jar"
    host_set steam 0
    host_set xmx 3g
    run_pzs run --print
    assert_status 0
    printf '%s\n' "$FX_INSTALL/jre64/bin/java" -cp 'java/.:java/projectzomboid.jar' -Djava.awt.headless=true \
        -Djava.library.path=linux64/ -XX:+UseZGC -Xms3g -Xmx3g -XX:+ExitOnOutOfMemoryError -Dzomboid.steam=0 -Drconlo \
        zombie/network/GameServer "-cachedir=$FX_CACHE" -servername "$FX_NAME" \
        "LD_LIBRARY_PATH=$FX_INSTALL/linux64:$FX_INSTALL:$FX_INSTALL/jre64/lib" > "$T_ROOT/want"
    assert_same "$T_ROOT/want" "$T_ROOT/stdout"
    write_launcher zombie/gameStates/MainScreenState
    : > "$FX_INSTALL/projectzomboid.jar"
    run_pzs run --print
    assert_status 0
    assert_line "$T_ROOT/stdout" './:./projectzomboid.jar'
    printf '{' > "$FX_INSTALL/ProjectZomboid64.json"
    assert_refused "not a launcher file: $FX_INSTALL/ProjectZomboid64.json"
}

case_11() {
    local _
    use_fixture c11
    mkdir -p "$FX_CACHE/pzs-state"
    exec 8>> "$FX_CACHE/pzs-state/reset.lock"
    flock -n 8
    start_server 8>&-
    sleep 1
    [ ! -e "$FX_LIVE_INI" ] || fail "a start wrote the live ini during a reset"
    [ ! -e "$FX_CACHE/fake.argv" ] || fail "java started during a reset"
    exec 8>&-
    wait_ready
    stop_server

    : > "$FX_CACHE/fake.slow"
    start_server
    for _ in $(seq 50); do
        [ "$(lock_status "$FX_CACHE/pzs-state/server.lock")" != 75 ] || break
        sleep 0.1
    done
    run_pzs stop
    assert_status 0
    assert_line "$T_ROOT/stdout" 'stop: stopped'
    rm -- "$FX_CACHE/fake.slow" "$FX_CACHE/fake.commands"

    start_server
    wait_ready
    SERVICE_RESULT=exit-code EXIT_CODE=exited EXIT_STATUS=75 run_pzs stop
    assert_status 0
    assert_line "$T_ROOT/stdout" 'stop: the main process of the unit has ended'
    assert_no_line "$FX_CACHE/fake.commands" 'quit'
    SERVICE_RESULT=success run_pzs stop
    assert_status 0
    assert_line "$T_ROOT/stdout" 'stop: stopped'
}

quits() {
    grep -cx quit "$FX_CACHE/fake.commands" || [ "$?" -eq 1 ]
}

case_12() {
    local _ starts tick status
    use_fixture c12
    write_state 1 "$(utc_at '-1 hour')"
    start_loop
    wait_ready
    sed -i 's/^MaxPlayers=16$/MaxPlayers=8/' "$FX/config/server.ini"
    mkdir -p "$FX_MOD"
    : > "$FX_MOD/x.lua"
    run_pzs tick
    assert_status 1
    assert_text "$T_ROOT/stderr" 'tick: FAIL no restart, the next start would be refused: unknown files in'
    assert_eq 0 "$(quits)" "no restart into a refused start"
    rm -r -- "$FX_MOD"
    printf '{' > "$FX_INSTALL/ProjectZomboid64.json"
    run_pzs tick
    assert_status 1
    assert_text "$T_ROOT/stderr" 'the next start would be refused: not a launcher file'
    rm -- "$FX_INSTALL/ProjectZomboid64.json"
    mkdir -p "${FX_MOD%/*}"
    chmod 0500 "${FX_MOD%/*}"
    sed -i 's/^mod=off$/mod=on/' "$FX/config/open.conf"
    run_pzs tick
    chmod 0700 "${FX_MOD%/*}"
    assert_status 1
    assert_text "$T_ROOT/stderr" "tick: FAIL no restart, cannot write in ${FX_MOD%/*}"
    sed -i 's/^mod=on$/mod=off/' "$FX/config/open.conf"
    assert_eq 0 "$(quits)" "no restart into a refused start"

    sed -i 's/^MaxPlayers=8$/MaxPlayers=300/' "$FX/config/server.ini"
    run_pzs tick
    assert_status 1
    assert_line "$T_ROOT/stdout" 'check: DIFF MaxPlayers: 32 -> 300'
    assert_eq 1 "$(quits)" "one restart for a value"
    run_pzs tick
    assert_status 1
    assert_line "$T_ROOT/stdout" 'tick: the game refused these values at the last restart; no restart'
    assert_eq 1 "$(quits)" "no second restart for a refused value"
    sed -i 's/^MaxPlayers=300$/MaxPlayers=20/' "$FX/config/server.ini"
    run_pzs tick
    assert_status 0
    assert_line "$T_ROOT/stdout" 'tick: restarted'
    [ ! -e "$FX_CACHE/pzs-state/tick.rejected" ] || fail "the refused values were not forgotten"

    : > "$FX_CACHE/fake.slow"
    write_state 1 "$(utc_at '-29 days')"
    starts=$(grep -c '^run: exec java' "$FX/server.out")
    "$T_REPO/scripts/pzs" tick > "$FX/tick.out" 2> "$FX/tick.err" &
    tick=$!
    T_PIDS+=("$tick")
    for _ in $(seq 100); do
        [ "$(grep -c '^run: exec java' "$FX/server.out")" -eq "$starts" ] || break
        sleep 0.1
    done
    write_state 1 "$(utc_at '-36 days')"
    status=0
    wait "$tick" || status=$?
    assert_eq 1 "$status" "tick over a week border: $(cat "$FX/tick.out" "$FX/tick.err")"
    assert_line "$FX/tick.out" 'check: DIFF ZombieLore.SprinterPercentage: 0 -> 2'
    [ ! -e "$FX_CACHE/pzs-state/tick.rejected" ] || fail "values of a new week count as refused"
    rm -- "$FX_CACHE/fake.slow"
    run_pzs tick
    assert_status 0
    assert_line "$T_ROOT/stdout" 'tick: restarted'
    stop_loop
}

case_13() {
    use_fixture c13
    host_set start_timeout 2
    mkdir -p "$FX_MOD"
    : > "$FX_MOD/.pzs-abc"
    : > "$FX_CACHE/fake.mute"
    start_server
    run_pzs ready
    assert_status 4
    assert_text "$T_ROOT/stderr" 'ready: FAIL rcon: '
    rm -- "$FX_CACHE/fake.mute"
    run_pzs ready
    assert_status 0
    assert_line "$T_ROOT/stdout" 'ready: the server answers'
    [ ! -e "$FX_MOD" ] || fail "a partial mod file stayed"
    : > "$FX_CACHE/fake.escape"
    run_pzs rcon players
    assert_status 0
    assert_line "$T_ROOT/stdout" '-x\x1b[2K'$'\xc5\x82'
    printf 'DiscordToken=\nWebhookAddress=old\n' >> "$FX_LIVE_INI"
    write_host_conf 'DiscordToken = SecretToken0001' 'WebhookAddress = SecretHook0001' 'Discordtoken = SecretTypo0001'
    run_pzs check --live
    assert_status 1
    assert_line "$T_ROOT/stdout" 'check: DIFF DiscordToken: differs'
    assert_line "$T_ROOT/stdout" 'check: DIFF WebhookAddress: differs'
    assert_line "$T_ROOT/stdout" 'check: DIFF Discordtoken: differs'
    assert_no_text "$T_ROOT/stdout" 'Secret'
    stop_server
    host_set start_timeout 30
    run_pzs ready
    assert_status 4
    assert_line "$T_ROOT/stderr" 'ready: FAIL the server does not run'
}

for number in 1 2 3 4 5 6 7 8 9 10 11 12 13; do
    T_CASE=$number
    "case_$number"
done
pass 13
