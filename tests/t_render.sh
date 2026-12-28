#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")/.."
source tests/lib.sh

INVARIANT='ini must hold Open=true and an empty Password='

render() {
    run_pzs render --out "$@"
}

assert_refused() {
    render "$FX/out" --week 1
    assert_status "$1"
    assert_text "$T_ROOT/stderr" "$2"
    assert_no_files "$FX/out"
}

changed_lines() {
    local status=0
    diff -- "$1" "$2" > "$T_ROOT/diff" || status=$?
    [ "$status" -le 1 ] || fail "diff exit $status"
    CHANGED=$(grep -c '^>' "$T_ROOT/diff" || [ "$?" -eq 1 ])
}

lua_loads() {
    PZS_LUA_FILE=$1 lua -e 'dofile(os.getenv("PZS_LUA_FILE")) assert(SandboxVars.VERSION == 6 and SandboxVars.DayLength == 9 and SandboxVars.Version == nil)' || fail "lua cannot load $1"
}

render_twice() {
    local week sha
    sha=$(sha256sum "$1")
    sha=${sha%% *}
    for week in 1 5 6 9; do
        render "$FX/a$week" --week "$week"
        assert_status 0
        assert_line "$T_ROOT/stdout" "render: week=$week preset_sha256=$sha out=$FX/a$week"
        render "$FX/b$week" --week "$week"
        assert_status 0
        assert_same "$FX/a$week/$FX_NAME.ini" "$FX/b$week/$FX_NAME.ini"
        assert_same "$FX/a$week/${FX_NAME}_SandboxVars.lua" "$FX/b$week/${FX_NAME}_SandboxVars.lua"
        lua_loads "$FX/a$week/${FX_NAME}_SandboxVars.lua"
        if grep -q $'\r' "$FX/a$week/${FX_NAME}_SandboxVars.lua"; then
            fail "CR in the week $week sandbox"
        fi
    done
}

case_1() {
    local out
    make_fixture c1
    grep -q $'\r$' "$FX_PRESET" || fail "the fixture preset lost its CRLF"
    render_twice "$FX_PRESET"
    out=$FX/a1/${FX_NAME}_SandboxVars.lua
    assert_eq 'SandboxVars = {' "$(sed -n 1p "$out")" "line 1"
    assert_eq '    VERSION = 6,' "$(sed -n 2p "$out")" "line 2"
    assert_line "$out" '    DayLength = 9,'
    assert_line "$out" '    Farming = 3,'
    assert_line "$out" '        Farming = 1.0'
    assert_line "$out" '        Strength = 2,'
    assert_line "$out" '        Strength = 3.0,'
    assert_line "$out" '        GlobalToggle = false,'
    assert_eq "$(wc -l < "$FX_PRESET")" "$(wc -l < "$out")" "line count"
    {
        grep -v -e '^#' -e '^$' "$FX/config/server.ini"
        printf '%s\n' 'DoLuaChecksum=true' 'RCONPort=27015' "RCONPassword=$FX_PASSWORD"
    } > "$FX/want.ini"
    assert_same "$FX/want.ini" "$FX/a1/$FX_NAME.ini"

    write_state 1 "$(utc_at '-29 days')"
    render "$FX/now"
    assert_status 0
    assert_text "$T_ROOT/stdout" 'render: week=5 '
    assert_same "$FX/a5/${FX_NAME}_SandboxVars.lua" "$FX/now/${FX_NAME}_SandboxVars.lua"

    if [ -n "${PZ_GAME_DIR:-}" ]; then
        make_fixture c1real
        FX_INSTALL=$PZ_GAME_DIR
        write_host_conf
        render_twice "$PZ_GAME_DIR/media/lua/shared/Sandbox/Apocalypse.lua"
        out=$FX/a1/${FX_NAME}_SandboxVars.lua
        assert_line "$out" '        Strength = 2,'
        assert_line "$out" '        Strength = 3.0,'
        assert_line "$out" '        PopulationPeakDay = 56,'
    fi
}

case_2() {
    local file=${FX_NAME}_SandboxVars.lua week
    make_fixture c2
    for week in 1 5 6 9; do
        render "$FX/w$week" --week "$week"
        assert_status 0
    done
    changed_lines "$FX/w1/$file" "$FX/w5/$file"
    assert_eq 3 "$CHANGED" "week 1 to 5"
    assert_line "$T_ROOT/diff" '>         RespawnHours = 336.0,'
    assert_line "$T_ROOT/diff" '>         RespawnUnseenHours = 72.0,'
    assert_line "$T_ROOT/diff" '>         RespawnMultiplier = 0.05,'
    changed_lines "$FX/w5/$file" "$FX/w6/$file"
    assert_eq 1 "$CHANGED" "week 5 to 6"
    assert_line "$T_ROOT/diff" '>         SprinterPercentage = 2,'
    changed_lines "$FX/w6/$file" "$FX/w9/$file"
    assert_eq 1 "$CHANGED" "week 6 to 9"
    assert_line "$T_ROOT/diff" '>         SprinterPercentage = 6,'
    assert_same "$FX/w1/$FX_NAME.ini" "$FX/w9/$FX_NAME.ini"
}

case_3() {
    local key mutation number=0
    for mutation in 's/^Open=true$/Open=false/' 's/^Password=$/Password=x/' '/^Password=$/d'; do
        number=$((number + 1))
        make_fixture "c3-$number"
        sed -i "$mutation" "$FX/config/server.ini"
        assert_refused 1 "$INVARIANT"
    done
    make_fixture c3host
    for key in Open Password DoLuaChecksum; do
        write_host_conf "$key = true"
        assert_refused 1 "key not allowed in host.conf: $key"
    done
    write_host_conf 'PublicName = a' '  Open=false'
    assert_refused 3 'host.conf: '
    write_host_conf
    printf 'RCONPassword=x\n' >> "$FX/config/server.ini"
    assert_refused 1 'key not allowed in server.ini: RCONPassword'
}

case_4() {
    local row
    make_fixture c4rows
    cp "$FX/config/sandbox.conf" "$FX/rows"
    printf '1 NoSuchKey 1\n' >> "$FX/config/sandbox.conf"
    assert_refused 1 'unknown sandbox key: NoSuchKey'
    for row in '1 DayLength nine' '5 Farming 2' '1 DayLength 9' '10 DayLength 9'; do
        cp "$FX/rows" "$FX/config/sandbox.conf"
        printf '%s\n' "$row" >> "$FX/config/sandbox.conf"
        assert_refused 1 "bad sandbox row: $row"
    done
    cp "$FX/rows" "$FX/config/sandbox.conf"

    sed -i 's/Version = 6,/Version = 7,/' "$FX_PRESET"
    assert_refused 3 "preset head not supported: $FX_PRESET"
    rm -- "$FX_PRESET"
    assert_refused 3 "$FX_PRESET"

    make_fixture c4host
    chmod 0644 "$FX/host.conf"
    assert_refused 3 'host.conf: '
    cp "$FX/config/host.conf.example" "$FX/host.conf"
    chmod 0600 "$FX/host.conf"
    assert_refused 3 'host.conf: RCONPassword must be 16 to 64 letters or digits'
    write_host_conf
    sed -i 's/^warn_seconds = 1$/surprise = 1/' "$FX/host.conf"
    assert_refused 3 'host.conf: '

    make_fixture c4name
    write_state 1 "$(utc_at '-1 day')"
    sed -i 's/^server_name=.*/server_name=../' "$FX/config/open.conf"
    assert_refused 1 'server_name'
    run_pzs paths
    assert_status 3
    assert_eq '' "$(cat "$T_ROOT/stdout")" "paths stdout"
    run_pzs
    assert_status 2
}

case_5() {
    local ini
    make_fixture c5
    write_host_conf 'Public = false' 'DefaultPort = 17000'
    printf '%s\n' 'Open=false' 'Password=old' 'ResetID=111' 'ServerPlayerID=222' 'Seed=abcSeed' 'MaxPlayers=2' > "$FX_LIVE_INI"
    mkdir -p "$FX_WORLD"
    : > "$FX_WORLD/map_t.bin"
    render "$FX/out" --week 1
    assert_status 0
    ini=$FX/out/$FX_NAME.ini
    assert_line "$ini" 'ResetID=111'
    assert_line "$ini" 'ServerPlayerID=222'
    assert_line "$ini" 'Seed=abcSeed'
    assert_line "$ini" 'Open=true'
    assert_line "$ini" 'Password='
    assert_line "$ini" 'MaxPlayers=16'
    assert_line "$ini" 'Public=false'
    assert_no_line "$ini" 'Public=true'
    assert_eq 'Public=false' "$(sed -n 3p "$ini")" "a template key is replaced in place"
    assert_line "$ini" 'DefaultPort=17000'
    assert_line "$ini" "RCONPassword=$FX_PASSWORD"
    assert_eq 600 "$(stat -c %a "$ini")" "ini mode"
    assert_no_text "$T_ROOT/stdout" "$FX_PASSWORD"
    assert_no_text "$T_ROOT/stderr" "$FX_PASSWORD"
    assert_no_text "$FX/out/${FX_NAME}_SandboxVars.lua" "$FX_PASSWORD"

    rm -- "$FX_WORLD/map_t.bin"
    render "$FX/out2" --week 1
    assert_status 0
    ini=$FX/out2/$FX_NAME.ini
    assert_line "$ini" 'ResetID=111'
    assert_line "$ini" 'ServerPlayerID=222'
    assert_no_text "$ini" 'Seed='
}

assert_broken() {
    rm -rf -- "${FX:?}/broken"
    cp -R "$FX/out" "$FX/broken"
    sed -i "$2" "$FX/broken/$1"
    run_pzs check --rendered "$FX/broken"
    assert_status 1
    assert_text "$T_ROOT/stdout" 'check: FAIL '
}

case_6() {
    local ini=$FX_NAME.ini lua=${FX_NAME}_SandboxVars.lua
    make_fixture c6
    render "$FX/out" --week 1
    assert_status 0
    run_pzs check --rendered "$FX/out"
    assert_status 0
    assert_line "$T_ROOT/stdout" 'check: OK'
    assert_broken "$ini" 's/^Open=true$/Open=false/'
    assert_broken "$ini" '1i Open=false'
    assert_broken "$ini" 's/^Password=$/Password=x/'
    assert_broken "$ini" '/^Password=$/d'
    assert_broken "$ini" 's/^DoLuaChecksum=true$/DoLuaChecksum=false/'
    assert_broken "$ini" 's/$/\r/'
    assert_broken "$ini" 's/^PublicName=.*/PublicName=\xc3\xb3/'
    assert_broken "$lua" 's/VERSION = 6,/VERSION = 5,/'
    assert_broken "$lua" 's/DayLength = 9,/DayLength = 4,/'
    rm -- "$FX/broken/$lua"
    run_pzs check --rendered "$FX/broken"
    assert_status 1
    assert_text "$T_ROOT/stdout" 'check: FAIL '

    sed -i 's/^mod=off$/mod=on/' "$FX/config/open.conf"
    run_pzs check --rendered "$FX/out"
    assert_status 1
    assert_text "$T_ROOT/stdout" 'DoLuaChecksum'
    render "$FX/on" --week 1
    assert_status 0
    assert_line "$FX/on/$ini" 'DoLuaChecksum=false'
    run_pzs check --rendered "$FX/on"
    assert_status 0
}

case_7() {
    local start
    make_fixture c7
    start=$(utc_at '-29 days')
    write_state 1 "$start"
    cp "$FX_STATE" "$FX/state.before"
    run_pzs week
    assert_status 0
    printf '%s\n' "week: season=1 week=5 of 9 start=$start started=1 over=0" \
        'week 5: ZombieConfig.RespawnHours = 336.0' \
        'week 5: ZombieConfig.RespawnUnseenHours = 72.0' \
        'week 5: ZombieConfig.RespawnMultiplier = 0.05' > "$FX/want"
    assert_same "$FX/want" "$T_ROOT/stdout"
    run_pzs week --at 9
    assert_status 0
    printf '%s\n' "week: season=1 week=5 of 9 start=$start started=1 over=0" \
        'week 9: ZombieLore.SprinterPercentage = 6' > "$FX/want"
    assert_same "$FX/want" "$T_ROOT/stdout"
    run_pzs week --at 10
    assert_status 2
    assert_same "$FX/state.before" "$FX_STATE"

    start=$(utc_at '+10 days')
    write_state 2 "$start"
    run_pzs week
    assert_status 0
    assert_line "$T_ROOT/stdout" "week: season=2 week=1 of 9 start=$start started=0 over=0"
    start=$(utc_at '-100 days')
    write_state 2 "$start"
    run_pzs week
    assert_status 0
    assert_line "$T_ROOT/stdout" "week: season=2 week=9 of 9 start=$start started=1 over=1"
}

case_8() {
    local content
    make_fixture c8
    run_pzs week
    assert_status 3
    assert_line "$T_ROOT/stderr" "state: missing: $FX_STATE"
    run_pzs season-init --season 4 --start 2027-01-02T03:04:05Z
    assert_status 0
    assert_line "$T_ROOT/stdout" 'season-init: wrote season=4 start=2027-01-02T03:04:05Z'
    printf 'season=4\nstart=2027-01-02T03:04:05Z\n' > "$FX/want"
    assert_same "$FX/want" "$FX_STATE"
    run_pzs season-init
    assert_status 1
    assert_same "$FX/want" "$FX_STATE"

    rm -- "$FX_STATE"
    run_pzs season-init --start 2027-13-01T00:00:00Z
    assert_status 2
    run_pzs season-init --season 0
    assert_status 2
    [ ! -e "$FX_STATE" ] || fail "a refused season-init wrote the state"
    run_pzs season-init
    assert_status 0
    assert_text "$T_ROOT/stdout" 'season-init: wrote season=1 start=20'
    run_pzs week
    assert_status 0
    assert_text "$T_ROOT/stdout" 'week=1 of 9'

    for content in '' 'season=1\n' 'season=0\nstart=2027-01-02T03:04:05Z\n' 'season=1\nstart=2027-02-30T03:04:05Z\n' \
        'season=1\nstart=2027-01-02T03:04:05Z\nextra=1\n' 'season=1\nstart=2027-01-02 03:04:05\n'; do
        printf '%b' "$content" > "$FX_STATE"
        run_pzs week
        assert_status 3
        assert_line "$T_ROOT/stderr" "state: corrupt: $FX_STATE"
    done
}

case_9() {
    local out
    make_fixture c9
    run_pzs paths
    assert_status 3
    write_state 3 "$(utc_at '-1 day')"
    run_pzs paths
    assert_status 0
    printf '%s\n' "NAME=$FX_NAME" "SAVES=$FX_CACHE/Saves/Multiplayer" "WORLD=$FX_WORLD" "ARCHIVE_DIR=$FX/archive" \
        "STATE=$FX_STATE" "STATE_NEXT=$FX_STATE.next" "RESET_LOCK=$FX_CACHE/pzs-state/reset.lock" \
        "SERVER_LOCK=$FX_CACHE/pzs-state/server.lock" "CONSOLE_LOG=$FX_CACHE/server-console.txt" \
        'WARN_SECONDS=1' 'AUTO_RESET=off' 'SEASON=3' 'SEASON_OVER=0' > "$FX/want"
    assert_same "$FX/want" "$T_ROOT/stdout"
    write_state 3 "$(utc_at '-64 days')"
    sed -i 's/^auto_reset=off$/auto_reset=on/' "$FX/config/open.conf"
    run_pzs paths
    assert_status 0
    assert_line "$T_ROOT/stdout" 'AUTO_RESET=on'
    assert_line "$T_ROOT/stdout" 'SEASON_OVER=1'

    ln -s "$FX_CACHE/Server" "$FX/link"
    for out in "$FX_CACHE/Server" "$FX_CACHE/Server/" "$FX/link"; do
        render "$out" --week 1
        assert_status 1
        assert_no_files "$FX_CACHE/Server"
    done
}

for number in 1 2 3 4 5 6 7 8 9; do
    T_CASE=$number
    "case_$number"
done
pass 9
