# Zomboid Seasons, open variant

This branch holds the config and the tools of a fully open, seasonal Project Zomboid server (Build 42.23).
A player joins with a name and a password of their own choice. There is no registration and no approval.
Another variant of this project lives on `main`.

A season has 9 weeks. The settings change in weeks 5, 6 and 9. After week 9 you start a new season with one command.
The tools open no network port and serve no web page.

To install the server or to operate it, read [docs/RUNBOOK.md](docs/RUNBOOK.md).

## Requirements

- Debian or Ubuntu with systemd 240 or later, and a user `pzuser`.
- The Project Zomboid dedicated server (Steam app 380870).
- bash, python3 3.8 or later, GNU tar, gzip, coreutils and flock (package `util-linux`).

Python needs no extra package. There is no build step.

## Config

| File | Content |
|---|---|
| `config/open.conf` | server name, mod switch, automatic reset switch, season length |
| `config/server.ini` | the server settings that this repo sets; a key that is not in the file keeps the game default |
| `config/sandbox.conf` | the world settings, one `week key value` row for each value |
| `/etc/zomboid-open/host.conf` | paths, memory, RCON port and RCON password of one host; never in git, mode 0600 |

The example of the host file is `config/host.conf.example`.

The world settings start from the `Apocalypse` preset of the installed game. The rows of `config/sandbox.conf` replace
single values. A row of week 5 applies from week 5 to the end of the season.

The tools refuse to start a server that is not open. The server settings always hold `Open=true` and an empty `Password=`.

A change applies at the next server start. The game writes its own copy of the settings again at each start.
Do not edit the files in `/home/pzuser/Zomboid/Server`.

## Commands

Run each command as `pzuser` in the repo folder.

| Command | Effect |
|---|---|
| `scripts/pzs week [--at N]` | shows the season, the week and the values that change in that week |
| `scripts/pzs render --out DIR [--week N]` | writes the two settings files into a test folder |
| `scripts/pzs check --rendered DIR` | checks the files in a test folder |
| `scripts/pzs check --live` | compares the live settings with the settings of the current week |
| `scripts/pzs tick [--dry-run]` | restarts the server when a setting must change; `--dry-run` only shows the changes |
| `scripts/pzs rcon WORD...` | sends one admin command to the running server |
| `scripts/pzs run [--print] [--first-start]` | writes the live settings and starts the server; `--print` only shows the start command |
| `scripts/pzs ready` | waits until the running server answers |
| `scripts/pzs stop` | saves the world and stops the server; systemd then starts it again |
| `scripts/pzs season-init [--season N] [--start UTC]` | writes a missing season state file |
| `scripts/pzs paths` | prints the paths that the reset script uses |
| `scripts/season-reset.sh [--if-due] [--no-warn]` | archives the world, proves the archive, deletes the world and starts the next season |

The exit codes are in the section "Season reset" of the runbook.

Two environment variables change the inputs. `PZ_HOST_CONF` is the path of the host file.
`PZ_CONF_DIR` is the folder of the three tracked config files.

## systemd units

| Unit | Task |
|---|---|
| `systemd/zomboid-open.service` | runs the server and starts it again after `scripts/pzs stop` |
| `systemd/zomboid-open-tick.timer` | starts the daily tick at 04:00 UTC |
| `systemd/zomboid-open-tick.service` | runs `season-reset.sh --if-due`, then `pzs tick` |

## Mod

`mod/ZomboidSeasons` is a small server mod that counts zombie kills in the server log. It is off (`mod=off`).
With `mod=on`, the tools also set `DoLuaChecksum=false`. The game then no longer finds changed Lua files of a client.

## Gate

Run the gate before each commit. It needs the folder of an installed game, but it starts no real server.

```bash
nix-shell
PZ_GAME_DIR=<game dir> scripts/gate.sh
```

`<game dir>` is the folder that holds `media/lua/shared/Sandbox/Apocalypse.lua`. A good run ends with a line that starts
with `gate: PASS 9 checks.` and has exit code 0.

## Not proven yet

- The start command on the dedicated server. The tools read it from the file `ProjectZomboid64.json` of the install.
- The effect in play of the changes in weeks 5, 6 and 9.
- The Steam mode (`steam = 1`).
- A run under systemd as `pzuser` on the real host.

The section "Client test list" of the runbook holds the tests that decide the open points in play.

## License

MIT, see [LICENSE](LICENSE).
