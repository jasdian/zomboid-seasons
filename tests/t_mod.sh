#!/usr/bin/env bash
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
server="$root/mod/ZomboidSeasons/media/lua/server"
harness="$root/tests/lua/harness.lua"

fail() {
    printf 't_mod: FAIL %s: %s\n' "$1" "$2"
    exit 1
}

tmp="$(mktemp -d "${PZ_TEST_TMP:-/var/tmp}/pzs-test.XXXXXX")"
cleanup() {
    if [[ -n "$tmp" && -d "$tmp" ]]; then
        rm -rf -- "$tmp"
    fi
}
trap cleanup EXIT

harness_must_fail() {
    local case_id="$1" line="$2" reason="$3" copy="$tmp/case$1" out
    cp -R -- "$server" "$copy"
    printf '\n%s\n' "$line" >>"$copy/ZomboidSeasons/Main.lua"
    if out="$(lua "$harness" "$copy" 2>&1)"; then
        fail "$case_id" "the harness passed a copy with: $line"
    fi
    grep -qF -- "$reason" <<<"$out" || fail "$case_id" "the harness failed for another reason: $out"
}

for name in Main Config KillTracker; do
    out="$(luac -p "$server/ZomboidSeasons/$name.lua" 2>&1)" || fail 1 "$out"
done

out="$(lua "$harness" "$server" 2>&1)" || fail 2 "$out"
grep -qxF '[ZomboidSeasons] Initialized (parts: KillCounter)' <<<"$out" || fail 2 "no Initialized line: $out"
grep -qxF '[ZomboidSeasons] kills top: alice=3 bob=1' <<<"$out" || fail 2 "no kills top line: $out"
if grep -qF 'ERROR' <<<"$out"; then
    fail 2 "ERROR line: $out"
fi

harness_must_fail 3 'getFileReader("x", false)' 'getFileReader is only for mods'

harness_must_fail 4 'Events.OnPlayerDeath.Add(function() end)' 'OnPlayerDeath'

status=0
hits="$(grep -rnE 'getFileReader|getFileWriter|\bio\.|\bos\.|ModData\.transmit|json' "$root/mod")" || status=$?
[[ "$status" -eq 1 ]] || fail 5 "banned call, or grep error $status: $hits"
files="$(cd "$root/mod" && find . ! -type d | LC_ALL=C sort)"
expected='./ZomboidSeasons/media/lua/server/ZomboidSeasons/Config.lua
./ZomboidSeasons/media/lua/server/ZomboidSeasons/KillTracker.lua
./ZomboidSeasons/media/lua/server/ZomboidSeasons/Main.lua
./ZomboidSeasons/mod.info'
[[ "$files" == "$expected" ]] || fail 5 "the mod folder holds: $files"

printf 't_mod: PASS 5 cases\n'
