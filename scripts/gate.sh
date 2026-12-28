#!/usr/bin/env bash
# Usage: PZ_GAME_DIR=<game dir> scripts/gate.sh   (inside nix-shell)
set -euo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")/.."

fail() {
    printf 'gate: FAIL %s %s\n' "$1" "$2"
    exit 1
}

ok() {
    printf 'gate: ok %s %s\n' "$1" "$2"
}

refuse_match() {
    local id=$1 text=$2 status=0 hits
    shift 2
    hits=$("$@") || status=$?
    [ "$status" -le 1 ] || fail "$id" "$text: the search ended with exit $status"
    [ -z "$hits" ] || fail "$id" "$text: $hits"
}

[ -n "${PZ_GAME_DIR:-}" ] || fail G2 'PZ_GAME_DIR is not set'
[ -f "$PZ_GAME_DIR/media/lua/shared/Sandbox/Apocalypse.lua" ] || fail G2 "no Apocalypse.lua below $PZ_GAME_DIR"
for tool in python3 lua luac shellcheck tar gzip flock sha256sum systemd-analyze git; do
    command -v "$tool" > /dev/null || fail G1 "tool not found: $tool"
done

for file in scripts/*.sh tests/*.sh; do
    bash -n "$file" || fail G1 "syntax: $file"
done
shellcheck -x scripts/*.sh tests/*.sh || fail G1 shellcheck
for file in scripts/pzs tests/fake_rcon.py; do
    python3 -c 'import ast, sys; ast.parse(open(sys.argv[1]).read())' "$file" || fail G1 "syntax: $file"
done
ok G1 'syntax and shellcheck'

work=$(mktemp -d "${PZ_TEST_TMP:-/var/tmp}/pzs-gate.XXXXXX")
trap 'rm -rf -- "$work"' EXIT
export PZ_GAME_DIR
tests=(G2:t_render:9 G3:t_run:13 G4:t_reset:11 G5:t_mod:5 G6:t_units:4)
pids=()
for entry in "${tests[@]}"; do
    IFS=: read -r id name count <<< "$entry"
    timeout -k 10 300 bash "tests/$name.sh" > "$work/$name.log" 2>&1 &
    pids+=("$!")
done
failed=
for index in "${!tests[@]}"; do
    IFS=: read -r id name count <<< "${tests[$index]}"
    status=0
    wait "${pids[$index]}" || status=$?
    last=$(tail -n 1 "$work/$name.log")
    if [ "$status" -ne 0 ] || [ "$last" != "$name: PASS $count cases" ]; then
        tail -n 20 "$work/$name.log"
        failed=${failed:-"$id $name exit $status, want '$name: PASS $count cases'"}
    else
        ok "$id" "$last"
    fi
done
[ -z "$failed" ] || fail "${failed%% *}" "${failed#* }"

refuse_match G7 'files of the removed stack' \
    git ls-files -- '*.rs' '*.html' '*.css' '*.js' '*.sql' '*.toml' Cargo.lock Dockerfile compose.yml
refuse_match G7 'code of the removed stack' \
    git grep -inE 'adduser|addsteamid|removeuserfromwhitelist|payment|promo|deposit|axum|sqlx|http\.server|BaseHTTPRequestHandler|text/html' -- . ':!scripts/gate.sh'
ok G7 'no code of the removed stack'

for file in README.md CLAUDE.md docs/RUNBOOK.md; do
    [ -s "$file" ] || fail G8 "missing: $file"
done
for heading in '## Move from the paid server' '## Way back'; do
    grep -qxF "$heading" docs/RUNBOOK.md || fail G8 "docs/RUNBOOK.md has no heading: $heading"
done
ok G8 'docs exist'

for line in 'Open=true' 'Password='; do
    [ "$(grep -cx -- "$line" config/server.ini)" = 1 ] || fail G9 "config/server.ini must hold one line: $line"
done
refuse_match G9 'not ASCII' env LC_ALL=C git grep -nIP '[^\x00-\x7F]' -- . ':!LICENSE'
addresses=$(git grep -hoIE '\b[0-9]{1,3}(\.[0-9]{1,3}){3}\b' -- . ':!LICENSE' | sort -u | { grep -vxE '127\.0\.0\.1|0\.0\.0\.0' || [ "$?" -eq 1 ]; })
[ -z "$addresses" ] || fail G9 "IP address in a tracked file: $addresses"
refuse_match G9 'a FIFO' git grep -n ListenFIFO -- . ':!scripts/gate.sh' ':!tests/t_units.sh'
ok G9 'open join, ASCII, no address, no FIFO'

printf 'gate: PASS 9 checks. Rust is removed: its 15 tests are gone with it and these checks replace them.\n'
