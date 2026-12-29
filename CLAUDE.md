# CLAUDE.md

## Project overview

A fully open, seasonal Project Zomboid server (Build 42.23). Any player joins with a name and a password
of their own choice. The repo holds the server config, one command-line tool, one reset script and an
optional Lua mod. It opens no network port of its own. Another variant of this project lives on `main`.

## Layout

| Path | Content |
|---|---|
| `config/open.conf` | server name, mod switch, automatic reset switch, season length |
| `config/server.ini` | the server ini keys that this repo sets |
| `config/sandbox.conf` | sandbox rows `week key value`; a row of a later week changes the value in that week |
| `config/host.conf.example` | example of the host file, which is never tracked |
| `scripts/pzs` | python3, standard library only: render, check, week, tick, rcon, ready, run, stop, season-init, paths |
| `scripts/season-reset.sh` | the season reset |
| `scripts/gate.sh` | the one gate |
| `systemd/` | the server unit, the daily tick service and its timer |
| `mod/ZomboidSeasons/` | the kill counter mod, not installed while `mod=off` |
| `tests/` | one test file for each part, plus the fake game parts that the tests use |
| `docs/RUNBOOK.md` | install, daily work, reset, way back |

## Commands

```bash
nix-shell
PZ_GAME_DIR=<game dir> scripts/gate.sh
bash tests/t_render.sh
```

Run the gate before each commit. Judge it by its exit code. `PZ_GAME_DIR` is the folder that holds
`media/lua/shared/Sandbox/Apocalypse.lua`. The tests start no real server and need no network.

## Invariants

- The rendered ini holds `Open=true` and an empty `Password=`. `pzs render` and `pzs run` refuse any other value.
- `mod=on` and `DoLuaChecksum=false` belong together, and `pzs` derives the second from the first. An extra
  Lua file on the server changes the Lua checksum, and the game then kicks each normal client.
- Only `pzs run` writes the live config, and only while it holds `server.lock`. The server start is the
  step that applies a change. A change on a running server needs `pzs stop`; systemd starts it again.
- The reset deletes a world only after the archive passed three proofs: `gzip -t`, an equal member list and
  `tar -d` against the world. The world is renamed before it is deleted.
- `season.state.next` exists only between the proof and the end of the commit step. `pzs run` finishes or
  undoes a half reset from it.
- There is no FIFO and no socket unit. Commands reach the server through RCON on 127.0.0.1. A command to a
  stopped server fails at once, so no old command waits for the next start.
- A missing or corrupt input is reported with exit 3. No command guesses the season week.
- Week values are absolute, so a second run changes nothing.

## Facts of the game (42.23.0)

- The server writes `<name>.ini` and `<name>_SandboxVars.lua` again at each start. Compare parsed values, never bytes.
- The sandbox file needs `VERSION = 6`. Without it the game converts `DayLength` from the old numbering.
- `ResetID`, `ServerPlayerID` and `Seed` come from the live ini. The game makes them.
- `getFileReader` and `getFileWriter` throw for Lua files inside the game folder. The mod keeps its state in ModData.
- Accounts, bans and roles are in `<cachedir>/db/<name>.db`. A reset keeps that file.
- The dedicated server names its class path and its JVM words in `ProjectZomboid64.json`. `pzs run` follows that file.
- `-adminpassword` shows the password in the process list and in the output. Never use it.

## House rules

- ASCII punctuation only. No comments in code, except a short usage header in a script.
- No secret, no IP address except 127.0.0.1 and 0.0.0.0, and no real host name in a tracked file.
- `host.conf` stays on the host with mode 0600.
