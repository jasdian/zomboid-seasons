#!/usr/bin/env bash
set -euo pipefail

repo=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
root=$(mktemp -d "${PZ_TEST_TMP:-/var/tmp}/pzs-test.XXXXXX")
trap 'rm -rf -- "$root"' EXIT
unit_path=/home/pzuser/zomboid-seasons
units=(zomboid-open.service zomboid-open-tick.service zomboid-open-tick.timer)

fail() {
    printf 't_units: FAIL %s\n' "$1"
    exit 1
}

make_copy() {
    local dir=$1 name
    mkdir -p "$dir/scripts"
    printf '#!/bin/sh\nexit 0\n' > "$dir/scripts/pzs"
    cp "$dir/scripts/pzs" "$dir/scripts/season-reset.sh"
    chmod 0755 "$dir/scripts/pzs" "$dir/scripts/season-reset.sh"
    for name in "${units[@]}"; do
        [ -f "$repo/systemd/$name" ] || fail "1: missing unit $name"
        sed -e "s#$unit_path#$dir#g" -e "s#^User=pzuser\$#User=$(id -un)#" "$repo/systemd/$name" > "$dir/$name"
    done
}

verify() {
    local dir=$1 status=0
    systemd-analyze verify "$dir/zomboid-open.service" "$dir/zomboid-open-tick.service" "$dir/zomboid-open-tick.timer" > "$dir/out" 2>&1 || status=$?
    printf '%s' "$status"
}

make_copy "$root/good"
status=$(verify "$root/good")
[ "$status" = 0 ] || fail "1: verify exit $status: $(cat "$root/good/out")"
[ ! -s "$root/good/out" ] || fail "1: verify output: $(cat "$root/good/out")"

service=$repo/systemd/zomboid-open.service
tick=$repo/systemd/zomboid-open-tick.service
if grep -nE 'ListenFIFO|Sockets=|zomboid\.control|/bin/sh' "$repo"/systemd/*; then
    fail "2: a FIFO, a socket or a shell in a unit"
fi
grep -qx 'StandardInput=null' "$service" || fail "2: StandardInput=null is absent"

grep -qx 'Restart=always' "$service" || fail "3: Restart=always is absent"
grep -qx 'RestartPreventExitStatus=78' "$service" || fail "3: RestartPreventExitStatus=78 is absent"
grep -qx "ExecStop=-$unit_path/scripts/pzs stop" "$service" || fail "3: ExecStop is not pzs stop"
want=$(printf '%s\n' "ExecStart=$unit_path/scripts/season-reset.sh --if-due" "ExecStart=$unit_path/scripts/pzs tick")
[ "$(grep '^ExecStart=' "$tick")" = "$want" ] || fail "3: the tick service order is not reset then tick"

make_copy "$root/bad"
sed -i 's/^Restart=always$/Restart=sometimes/' "$root/bad/zomboid-open.service"
verify "$root/bad" > /dev/null
[ -s "$root/bad/out" ] || fail "4: a bad Restart value gives no output"

printf 't_units: PASS 4 cases\n'
