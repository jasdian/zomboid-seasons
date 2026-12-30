# Runbook of the open server

This runbook is for the owner of the server. The host runs Debian or Ubuntu with systemd.

**Two shells.** Each step names the shell that runs it.

- **root**: a root shell on the host.
- **pzuser**: open a second terminal, become root, then run these two lines. The second line fails before the clone in
  step 9 of the move. That is normal.

```bash
su - pzuser
cd /home/pzuser/zomboid-seasons
```

**Paths.** The commands use the paths of `config/host.conf.example`. The game is in `/home/pzuser/pzserver`.
The game data is in `/home/pzuser/Zomboid`. The server name is `zomboid-open`. Change the commands if your host differs.

**Not proven yet.** Nobody has tested these points:

- The start command on the dedicated server. The tools take it from the file `ProjectZomboid64.json` of the install.
  The test server on the developer host used the client copy of the game.
- The effect in play of the changes in weeks 5, 6 and 9.
- The Steam mode (`steam = 1`), and thus `MaxAccountsPerUser` and `banid`.
- A run under systemd as `pzuser` on this host.

**Stop rule.** If a step does not show the result that the text names, stop there. Do not do the next step.

## Move from the paid server

The new server has its own name, `zomboid-open`. The world, the settings file and the account database of the paid server
stay untouched. The two servers cannot run at the same time on one host.

Do these steps one time, in this order.

1. **root**: Install the tools.

   ```bash
   apt-get update
   apt-get install -y python3 git tar gzip util-linux openssl sqlite3 tmux
   python3 --version
   ```

   You see `Python 3.8` or a later version.

2. **root**: Stop the containers of the paid server. Do this first, because the backend writes `Open=false` at each start.

   ```bash
   docker stop zomboid-seasons zomboid-status
   docker ps --filter name=zomboid- --format '{{.Names}}'
   ```

   The second command prints nothing. If it prints a name, stop that container too.

3. **root**: Stop the old game units.

   ```bash
   systemctl disable --now zomboid.service zomboid.socket
   systemctl is-active zomboid.service zomboid.socket
   pgrep -u pzuser -a java
   ```

   The second command prints `inactive` or `failed` for each unit. The third command prints nothing.

4. **root**: Remove the old command pipe.

   ```bash
   rm -f -- /home/pzuser/pzserver/zomboid.control
   ls /home/pzuser/pzserver/zomboid.control
   ```

   The second command prints `No such file or directory`.

5. **root**: Compare the size of the data with the free space.

   ```bash
   du -shc /home/pzuser/pzserver /home/pzuser/Zomboid/Server /home/pzuser/Zomboid/db /home/pzuser/Zomboid/Saves/Multiplayer/zomboid-seasons
   df -h /home/pzuser
   ```

   The value in the column `Avail` is larger than two times the `total` line.

6. **root**: Make the backup. It holds the old settings, the old accounts, the old world and the old game files.

   ```bash
   install -d -m 0700 -o pzuser -g pzuser /home/pzuser/before-open
   cp -a /home/pzuser/Zomboid/Server /home/pzuser/Zomboid/db /home/pzuser/before-open/
   cp -a /home/pzuser/Zomboid/Saves/Multiplayer/zomboid-seasons /home/pzuser/before-open/world
   cp -a /home/pzuser/pzserver /home/pzuser/before-open/pzserver
   ```

   Each command prints nothing.

7. **root**: Compare the backup with the source.

   ```bash
   diff -r /home/pzuser/Zomboid/Server /home/pzuser/before-open/Server &&
   diff -r /home/pzuser/Zomboid/db /home/pzuser/before-open/db &&
   diff -r /home/pzuser/Zomboid/Saves/Multiplayer/zomboid-seasons /home/pzuser/before-open/world &&
   diff -r /home/pzuser/pzserver /home/pzuser/before-open/pzserver &&
   echo backup-ok
   ```

   The last line is `backup-ok`.

8. **root**: Move the old mod out of the game folder.

   ```bash
   mv /home/pzuser/pzserver/media/lua/server/ZomboidSeasons /home/pzuser/before-open/ZomboidSeasons
   ls -d /home/pzuser/pzserver/media/lua/server/ZomboidSeasons
   ```

   The second command prints `No such file or directory`. The new server refuses to start while unknown files are in that folder.

9. **pzuser**: Clone the branch. `<repo-url>` is the address of this repository. `<branch>` is the branch of the open variant.

   ```bash
   git clone --branch <branch> --single-branch <repo-url> /home/pzuser/zomboid-seasons
   cd /home/pzuser/zomboid-seasons
   ls -l scripts/pzs
   ```

   The last line starts with `-rwx`.

10. **pzuser**: Update the game files to the public Steam branch. Do not add `-beta`.

    ```bash
    steamcmd +force_install_dir /home/pzuser/pzserver +login anonymous +app_update 380870 validate +quit
    ```

    You see `Success! App '380870' fully installed.` If Steam refuses the anonymous login, use your Steam account name
    in place of `anonymous`.

11. **pzuser**: Make sure that the install has the expected layout.

    ```bash
    cd /home/pzuser/pzserver
    ls -d jre64/bin/java jre64/lib/libjsig.so linux64 ProjectZomboid64.json media/lua/shared/Sandbox/Apocalypse.lua
    grep -A 4 -e mainClass ProjectZomboid64.json
    grep -i betakey steamapps/appmanifest_380870.acf
    cd /home/pzuser/zomboid-seasons
    ```

    `ls` prints five names and no error. The first `grep` shows the class `zombie/network/GameServer` and a class path with
    `projectzomboid.jar`. The second `grep` prints nothing, or a line with an empty value or `public`.
    A different branch name means that Steam still holds the old branch. Then stop here.

12. **root**: Make the host file and put a new RCON password in it.

    ```bash
    install -d -m 0755 /etc/zomboid-open
    install -m 0600 -o pzuser -g pzuser /home/pzuser/zomboid-seasons/config/host.conf.example /etc/zomboid-open/host.conf
    printf 's/^RCONPassword = .*/RCONPassword = %s/\n' "$(openssl rand -hex 16)" | sed -i -f - /etc/zomboid-open/host.conf
    stat -c '%U %a' /etc/zomboid-open/host.conf
    grep -c CHANGE-ME /etc/zomboid-open/host.conf
    ```

    The last two commands print `pzuser 600` and `0`.

13. **root**: Examine the other values of `/etc/zomboid-open/host.conf`.

    ```bash
    free -g
    nano /etc/zomboid-open/host.conf
    ```

    `install` and `cachedir` name your folders. `xmx` is the memory of the server. It is smaller than the free memory.

14. **pzuser**: Make the folders for the archives and the season state.

    ```bash
    install -d -m 0700 /home/pzuser/season-archives /home/pzuser/Zomboid/pzs-state
    ls -ld /home/pzuser/season-archives /home/pzuser/Zomboid/pzs-state
    ```

    Each line starts with `drwx------`.

15. **pzuser**: Test the settings in a scratch folder. Then remove the folder, because its ini holds the RCON password.

    ```bash
    scripts/pzs render --week 1 --out /home/pzuser/render-test
    scripts/pzs check --rendered /home/pzuser/render-test
    rm -r -- /home/pzuser/render-test
    ```

    You see a line that starts with `render: week=1`, then `check: OK`.

16. **pzuser**: Compare the start command with the files of the install.

    ```bash
    scripts/pzs run --print
    cat /home/pzuser/pzserver/ProjectZomboid64.json
    cat /home/pzuser/pzserver/start-server.sh
    ```

    The `-cp` value holds the entries of `classpath`. The words of `vmArgs` are there, except the memory and `-Dzomboid.steam`.
    The last line is the library path. It holds each folder that `LD_LIBRARY_PATH` names in `start-server.sh` and that exists.
    One folder can be missing: `natives`. The tools leave it out, because an old `natives` folder can hold old libraries.
    If a different folder is missing in that line, stop here. The function `java_layout` in `scripts/pzs` then needs a change.

17. **root**: Open the two game ports. Do not open the RCON port (27015). If you use a different firewall, set the same rules there.

    ```bash
    ufw allow 16261/udp
    ufw allow 16262/udp
    ufw status
    ```

    The list shows `16261/udp` and `16262/udp` with `ALLOW`. It does not show 27015.

## First start and admin password

The game asks for the admin password one time, in a terminal. Thus the first start is by hand, without systemd.
Do not use the game option `-adminpassword`. It shows the password in the process list and in the output.

1. **pzuser**, terminal A: Start the server.

   ```bash
   cd /home/pzuser/zomboid-seasons
   umask 077
   scripts/pzs run --first-start
   ```

   You see `run: new season state season=1 start=<time>` and `run: exec java week=1 mod=off`. Then the game output starts.

2. **pzuser**, terminal A: Type the admin password when the game asks for it. Type it again to confirm it.
   The terminal shows the text that you type.

   You see `Administrator account 'admin' created.` If the start stops before this line, do step 1 again.

3. **pzuser**, terminal B: Read the game version.

   ```bash
   cd /home/pzuser/zomboid-seasons
   grep -m 1 'version=' /home/pzuser/Zomboid/server-console.txt
   ```

   The line shows `version=42.23`. If it shows a different version, stop the server with step 6 and do not continue.

4. **pzuser**, terminal B: Wait until the server answers. The first start makes the world, so it can take several minutes.

   ```bash
   scripts/pzs rcon players
   ```

   The server is ready when you see `Players connected (0):`. Before that, the command ends with exit code 4. Then do it again.

5. **pzuser**, terminal B: Compare the live settings with the target.

   ```bash
   scripts/pzs check --live
   ```

   You see `check: OK live matches week 1`.

6. **pzuser**, terminal B: Stop the server.

   ```bash
   scripts/pzs stop
   ```

   You see `stop: stopped`. Terminal A shows the prompt again.

7. **pzuser**: Do this step only if the season must start at a different moment than step 1. The time is in UTC.

   ```bash
   rm -- /home/pzuser/Zomboid/pzs-state/season.state
   scripts/pzs season-init --start 2027-01-08T18:00:00Z
   scripts/pzs week
   ```

   You see `season-init: wrote season=1 start=<your time>`. The last command shows the same start time.
   A server that runs before this time uses the values of week 1.

8. **root**: Install the units and start them.

   ```bash
   cp /home/pzuser/zomboid-seasons/systemd/zomboid-open.service /home/pzuser/zomboid-seasons/systemd/zomboid-open-tick.service /home/pzuser/zomboid-seasons/systemd/zomboid-open-tick.timer /etc/systemd/system/
   systemctl daemon-reload
   systemctl enable --now zomboid-open.service zomboid-open-tick.timer
   systemctl is-active zomboid-open.service zomboid-open-tick.timer
   ```

   The last command prints `active` two times. If you use a different user or path, change the copies in `/etc/systemd/system`.

9. **pzuser**: Do steps 4 and 5 again. You see the same results.

10. Do items 1 to 6 of the client test list before you announce the server.

## Daily work

The timer starts a tick each day at 04:00 UTC. The tick compares the live settings with the settings of the current week.
If they differ, it warns the players, waits 5 minutes and restarts the server one time. If they are equal, it does nothing.

**Look at the server.**

1. **pzuser**: Show the season and the week.

   ```bash
   scripts/pzs week
   ```

   You see `week: season=1 week=<N> of 9 start=<time> started=1 over=0`. After week 9 you see `over=1`.

2. **pzuser**: Show the changes that the next tick makes.

   ```bash
   scripts/pzs tick --dry-run
   ```

   You see `tick: week=<N> no change`, or one `tick: change` line for each value. The command changes nothing.

3. **pzuser**: Compare the live settings with the target.

   ```bash
   scripts/pzs check --live
   ```

   You see `check: OK live matches week <N>`. A `check: DIFF` line names a value that the next tick corrects.

4. **root**: Look for failed units.

   ```bash
   systemctl --failed
   ```

   The list does not show `zomboid-open.service` or `zomboid-open-tick.service`.

5. **root**: Read the log.

   ```bash
   journalctl -u zomboid-open -u zomboid-open-tick --since yesterday
   ```

   A good day shows one `season-reset: not due` line and one `tick:` line. The log holds names and addresses of players. Do not publish it.

6. **root**: Look at the disk. The game keeps up to 5 copies of the world from its starts, and the archives stay until you remove them.

   ```bash
   du -sh /home/pzuser/Zomboid/backups /home/pzuser/season-archives
   df -h /home/pzuser
   ```

   The free space is larger than two times the size of the world. To keep fewer copies, add the line `BackupsCount=3` to
   `config/server.ini`.

**Change a value.** Make the change in git, not in the live files.

1. On your computer, edit the file in `config/`. Commit the change and push it.
2. **pzuser**: Get the change on the host.

   ```bash
   git pull --ff-only
   scripts/pzs tick --dry-run
   ```

   You see one `tick: change` line for each value that you changed in `server.ini` or `sandbox.conf`, and for `mod`.
   There is no line for `auto_reset` and `season_weeks`. They apply at once, so stop here for these two.
   There is no line for a row of a later week. `scripts/pzs week --at <N>` shows it, and it applies in that week. Stop here too.
   There is no line for `parts` in the mod. It applies at the next start.
   For `server_name`, use the procedure "Change the server name" below in place of these steps.

3. **pzuser**: Warn the players and restart the server. systemd starts it again with the new values.

   ```bash
   scripts/pzs rcon 'servermsg "Restart in 1 minute: settings change"'
   sleep 60
   scripts/pzs stop
   ```

   You see `Message sent.` and `stop: stopped`.

4. **pzuser**: Wait until `scripts/pzs rcon players` answers. Then compare the live settings with the target.

   ```bash
   scripts/pzs check --live
   ```

   You see `check: OK live matches week <N>`.

**Change the host file.** Stop the server before you edit the file. A new RCON password does not match a server that still runs.

1. **root**: Stop the server, edit the file and start the server.

   ```bash
   systemctl stop zomboid-open.service
   nano /etc/zomboid-open/host.conf
   systemctl start zomboid-open.service
   ```

   `scripts/pzs rcon players` answers after some minutes.

**Defaults that you can change.** This table lists each default, with the file and the line to change.

| Default in force | File | Line | Effect of a different value |
|---|---|---|---|
| A new name needs no approval | none | none | `AutoCreateUserInWhiteList` does not exist in 42.23. The tools refuse this key. |
| Mod off | `config/open.conf` | `mod=off` | `on`: one kill line per game day in the log. The game then no longer finds changed client Lua files. |
| Mod part: kill counter | `mod/ZomboidSeasons/media/lua/server/ZomboidSeasons/Config.lua` | `parts = { KillCounter = true }` | `false`: the mod does not count kills. |
| Starter kit | `config/server.ini` | `SpawnItems=...` | An empty value gives no kit. Do not put a space in the list. |
| Player damage on | `config/server.ini` | `PVP=true` | `false`: no player can hurt a different player. |
| No PVP switch for a player | `config/server.ini` | `SafetySystem=false` | `true`: each player has a PVP switch. Two players with the switch off cannot hurt each other. |
| 16 players | `config/server.ini` | `MaxPlayers=16` | For `32`, also increase `xmx` in the host file. |
| 2 names per Steam user | `config/server.ini` | `MaxAccountsPerUser=2` | `1`: a player with a lost password needs you. `0`: no limit. |
| Safehouse claims on | `config/server.ini` | `PlayerSafehouse=true` | `false`: nobody can claim a base. |
| Raids: loot in a claimed base | `config/server.ini` | `SafehouseAllowLoot=true` | `false`: a stranger cannot take items from a claimed base. |
| Claims stop fire | `config/server.ini` | `SafehouseAllowFire=false` | `true`: fire can burn a claimed base. |
| Claim after one game day | `config/server.ini` | `SafehouseDaySurvivedToClaim=1` | `0`: a new character can claim at once. |
| Unused claim ends after 720 hours | `config/server.ini` | `SafeHouseRemovalTime=720` | `144` is the advice for a public server. It frees unused bases after 6 real days. |
| Fire on | `config/server.ini` | `NoFire=false` | `true`: no fire at all, except campfires. Molotovs then do nothing. |
| Raids: sledgehammer works everywhere | `config/server.ini` | `SledgehammerOnlyInSafehouse=false` | `true`: it works only in your own safehouse. With `false`, a stranger can break a claimed base, also while its owner is offline. |
| Server shows in the public list | `config/server.ini` | `Public=true` | `false`: not in the in-game list. With Steam on, it stays in the Steam browser. |
| Names use ASCII letters only | `config/server.ini` | no line; add `AllowNonAsciiUsername=true` | Players can then use letters such as `L` with a stroke. The admin commands are harder to type. |
| Server name and save folder | `config/open.conf` | `server_name=zomboid-open` | A new name starts with a new world and no accounts. Read the warning below. |
| Reset by command | `config/open.conf` | `auto_reset=off` | `on`: the first tick after week 9 runs the season reset without you. |

**Warning.** Do not set `server_name=zomboid-seasons`. The open server then uses the world, the settings and the accounts of
the paid server. The first reset archives that world and deletes it. The way back then needs the backup in `before-open`.

A player name has 2 to 32 characters. The game refuses the characters `; @ $ , / . ' ? "` and the backslash.

**Change the server name.** The old world, settings and accounts stay on the disk.

1. On your computer, change the line `server_name=` in `config/open.conf`. Commit the change and push it.
2. **root**: Stop the timer and the server.

   ```bash
   systemctl stop zomboid-open-tick.timer zomboid-open-tick.service zomboid-open.service
   ```

3. **pzuser**: Move the season state away. Without this step, the new world starts in the week of the old season.

   ```bash
   mv /home/pzuser/Zomboid/pzs-state/season.state /home/pzuser/season.state.old-name
   git pull --ff-only
   ```

   `git pull` brings the new `server_name`.

4. Do steps 1 to 6 of the section "First start and admin password". The new name has no account database.
5. **root**: Start the server and the timer.

   ```bash
   systemctl start zomboid-open.service zomboid-open-tick.timer
   ```

   `scripts/pzs rcon players` answers after some minutes.

**The game refuses a value.** The tick shows `check: DIFF <key>: <live> -> <target>` after its restart. The value is
outside the range of the game. The tick does not restart again for the same value. Correct the value in `config/`.

**The server does not start.**

1. **root**: Read the reason.

   ```bash
   systemctl status zomboid-open.service
   journalctl -u zomboid-open -n 50
   ```

   A refused start shows `run: refused: <reason>` and exit code 78. systemd does not try again after code 78.
   Five starts in 10 minutes also end in a failed unit.

2. Correct the cause that the line names.
3. **root**: Start the server again.

   ```bash
   systemctl reset-failed zomboid-open.service
   systemctl start zomboid-open.service
   ```

   `systemctl is-active zomboid-open.service` prints `active`.

**The season state is missing or corrupt.** The log shows `run: WARN sandbox kept as is: state: ...`. The server runs with
the settings of its last good start, and the tick fails each day.

1. **pzuser**: Move a corrupt file away. Skip this step if the file is missing.

   ```bash
   mv /home/pzuser/Zomboid/pzs-state/season.state /home/pzuser/Zomboid/pzs-state/season.state.bad
   ```

2. **pzuser**: Write the state again. Use the number and the start time of the current season. For a later season, the
   stamp in the name of the newest archive is almost the start time.

   ```bash
   scripts/pzs season-init --season 1 --start 2027-01-08T18:00:00Z
   scripts/pzs week
   ```

   The last command shows the correct season and week. The next tick applies the values.

## Season reset

The reset archives the world, proves the archive, deletes the world and starts the next season in week 1.
Characters and buildings go. Accounts, roles, bans and the admin password stay.

With `auto_reset=off`, the server keeps the values of week 9 until you run this command. You can also run it before the end of week 9.

1. **pzuser**: Open a `tmux` session. The reset then continues when your connection closes.

   ```bash
   tmux new -s reset
   cd /home/pzuser/zomboid-seasons
   ```

   You see a prompt with a status bar at the bottom.

2. **pzuser**: Start the reset. It warns the players 5 minutes before the stop. With `--no-warn` it stops the server at once.

   ```bash
   scripts/season-reset.sh
   echo "exit=$?"
   ```

   You see a line for each step, in the order lock, preflight, warn, stop, archive, prove, commit, delete.
   The last lines are `season-reset: OK season=<S> archive=<path>` and `exit=0`.

3. **pzuser**: Wait until `scripts/pzs rcon players` answers. systemd starts the server with a new world.

   ```bash
   scripts/pzs week
   scripts/pzs check --live
   ```

   You see the next season number with `week=1`, then `check: OK live matches week 1`.

A failure prints `season-reset: FAIL step=<step> code=<n>: <text>`. The world is safe:

- After a failure in a step before `commit`, the old world and the old season stay. systemd starts the old world again.
- After a failure or a power loss in `commit` or `delete`, the proven archive exists. The next start completes the reset or
  undoes it. The log shows `run: reset finished` or `run: reset undone`.
- The script never deletes a world that has no proven archive.

| Exit code | Meaning | What to do |
|---|---|---|
| 0 | done, or nothing to do | nothing |
| 1 | a check failed, values differ, or a config value is not allowed | read the line, correct the value |
| 2 | wrong command options | correct the command |
| 3 | an input is missing or corrupt: host file, state, preset or world; also too little free space | read the line, correct the input |
| 4 | the server did not stop, did not come back, or RCON failed | read the log, then do "The server does not stop" below |
| 5 | the archive was not written (reset only) | examine the disk, run the reset again |
| 6 | the proof of the archive failed (reset only) | examine the disk, run the reset again |
| 75 | a reset or a server already runs | wait until the other process ends |
| 78 | the start was refused (`pzs run` only) | read `run: refused: <reason>`, correct the cause |

**The server does not stop.** Use this procedure when RCON gives exit code 4 and the server runs.

1. **root**: Restart the server with systemd. The stop can take up to 6 minutes.

   ```bash
   systemctl restart zomboid-open.service
   systemctl is-active zomboid-open.service
   ```

   The second command prints `active`.

2. **pzuser**: Wait until `scripts/pzs rcon players` answers. Then run your command again.

**Test an archive.** Do this one time after each reset. Use the archive path from the `season-reset: OK` line.

1. **pzuser**: Compare the archive with its hash file. The example uses season 1.

   ```bash
   cd /home/pzuser/season-archives
   ls -lh
   sha256sum -c zomboid-open-season-01-<stamp>.tar.gz.sha256
   ```

   You see the archive name and `OK`.

2. **pzuser**: Unpack it into a scratch folder.

   ```bash
   install -d -m 0700 /home/pzuser/restore-test
   tar -xzf zomboid-open-season-01-<stamp>.tar.gz -C /home/pzuser/restore-test
   ls /home/pzuser/restore-test/zomboid-open/map_t.bin
   ```

   The last command prints the path of the file and no error.

3. **pzuser**: Remove the scratch folder when you do not need it.

   ```bash
   rm -r -- /home/pzuser/restore-test
   ```

   The command prints nothing.

**Play an archived world again.** Nobody has tested this procedure with a real world. Do steps 1 and 2 of the archive test first.

1. **root**: Stop the server and the timer.

   ```bash
   systemctl stop zomboid-open-tick.timer zomboid-open-tick.service zomboid-open.service
   systemctl is-active zomboid-open.service
   ```

   The second command prints `inactive`.

2. **pzuser**: Move the current world and its state away. Then move the old world to its place.

   ```bash
   install -d -m 0700 /home/pzuser/replaced
   mv /home/pzuser/Zomboid/Saves/Multiplayer/zomboid-open /home/pzuser/replaced/zomboid-open
   mv /home/pzuser/Zomboid/pzs-state/season.state /home/pzuser/replaced/season.state
   sed -i '/^ResetID=/d' /home/pzuser/Zomboid/Server/zomboid-open.ini
   mv /home/pzuser/restore-test/zomboid-open /home/pzuser/Zomboid/Saves/Multiplayer/zomboid-open
   ls /home/pzuser/Zomboid/Saves/Multiplayer/zomboid-open/map_t.bin
   ```

   The last command prints the path of the file. The `sed` line removes the world number of the newer season. The game then
   makes a new number, and each client drops its local copy of the newer world.

3. **pzuser**: Write the state of the old season. A start 8 weeks ago gives week 9.

   ```bash
   cd /home/pzuser/zomboid-seasons
   scripts/pzs season-init --season 1 --start "$(date -u -d '8 weeks ago' +%Y-%m-%dT%H:%M:%SZ)"
   scripts/pzs week
   ```

   You see `season=1 week=9 of 9`.

4. **root**: Start the server and the timer.

   ```bash
   systemctl start zomboid-open.service zomboid-open-tick.timer
   ```

   `scripts/pzs rcon players` answers after some minutes.

**Remove an old archive.** No tool removes an archive. Remove the `.tar.gz` file and its `.sha256` file by hand when you do not need them.

## Griefers

The server has no approval step, so a stranger can always join. These commands are your tools. Run them as **pzuser** in the repo folder.
Put the complete game command in single quotes. Put a player name in double quotes.
Never leave out the single quotes. They stop the shell when a player name holds a shell command.

| Task | Command | Reply |
|---|---|---|
| List the players | `scripts/pzs rcon players` | `Players connected (<n>):` and the names |
| Send a message to all players | `scripts/pzs rcon 'servermsg "Text"'` | `Message sent.` |
| Remove a player now; the player can join again | `scripts/pzs rcon 'kickuser "NAME"'` | `User NAME kicked.` |
| Ban a name | `scripts/pzs rcon 'banuser "NAME"'` | `System banned user NAME` |
| Remove the ban of a name | `scripts/pzs rcon 'unbanuser "NAME"'` | `System unbanned user NAME` |
| Ban a Steam user and all names of that user | `scripts/pzs rcon 'banid "STEAMID"'` | a line that starts with `System banned SteamID` |
| Make a player a moderator | `scripts/pzs rcon 'setaccesslevel "NAME" "moderator"'` | see the check below |
| Take the rights away | `scripts/pzs rcon 'setaccesslevel "NAME" "user"'` | see the check below |

- `banuser` stops one name. The same person can join with a new name, so also use `banid`.
- `banid` works only with `steam = 1`. In the other mode the reply is `Server is not in Steam mode`.
- A wrong role name gives a reply with the list of valid roles. `admin` gives all rights.
- Bans and roles are in `/home/pzuser/Zomboid/db/zomboid-open.db`. They survive a season reset.
- You can also log in to the game as `admin` and use the admin panel.

**Find the Steam ID of a name.**

1. **pzuser**: Read the account database. This command cannot change it.

   ```bash
   sqlite3 -readonly /home/pzuser/Zomboid/db/zomboid-open.db "SELECT steamid, username FROM whitelist ORDER BY id DESC LIMIT 50;" | cat -v
   ```

   You see the 50 newest accounts as `<Steam ID>|NAME`. The first part is empty when the server ran without Steam.
   Do not type or paste a player name into a different shell command. A name can hold characters that the shell runs.

**Look for accounts without password protection.** The game accepts any password for an account with `authType` 2.
A changed client can make such an account. The hole is in the game, and this repo cannot close it.

1. **pzuser**: List the accounts with an unusual `authType`.

   ```bash
   sqlite3 -readonly /home/pzuser/Zomboid/db/zomboid-open.db "SELECT authType, username FROM whitelist WHERE authType IS NOT 1;" | cat -v
   ```

   No output means that no such account exists.

2. **pzuser**: If the command shows a name, ban it or give it a new password. A new password also sets `authType` to 1.

   ```bash
   scripts/pzs rcon 'setpassword "NAME" "NEW-PASSWORD"'
   ```

   The reply starts with `Your new password is`. It shows a coded text, not the password that you typed.

Use the same `setpassword` command for a player who lost the password. The password shows in the process list for a moment, and
it can reach the server log. Use a temporary password that you use nowhere else.

## Game update

A client and a server with different game versions cannot play together. Update the server soon after Steam updates the clients.

1. **pzuser**: Warn the players.

   ```bash
   scripts/pzs rcon 'servermsg "Server stops in 5 minutes: game update"'
   ```

   You see `Message sent.`

2. **root**: Stop the server and the timer. Do not use `scripts/pzs stop` here, because systemd then starts the server again.

   ```bash
   sleep 300
   systemctl stop zomboid-open-tick.timer zomboid-open-tick.service zomboid-open.service
   systemctl is-active zomboid-open.service
   ```

   The last command prints `inactive`.

3. **pzuser**: Copy the world. Use the current date in the name.

   ```bash
   cp -a /home/pzuser/Zomboid/Saves/Multiplayer/zomboid-open /home/pzuser/world-before-update-2027-01-31
   diff -r /home/pzuser/Zomboid/Saves/Multiplayer/zomboid-open /home/pzuser/world-before-update-2027-01-31 && echo copy-ok
   ```

   You see `copy-ok`.

4. **pzuser**: Update the game files.

   ```bash
   steamcmd +force_install_dir /home/pzuser/pzserver +login anonymous +app_update 380870 validate +quit
   ```

   You see `Success! App '380870' fully installed.`

5. **pzuser**: Test the settings with the new game files.

   ```bash
   scripts/pzs render --out /home/pzuser/render-test
   scripts/pzs check --rendered /home/pzuser/render-test
   rm -r -- /home/pzuser/render-test
   ```

   You see a `render:` line, then `check: OK`. A new `preset_sha256` value means that the game changed its preset.
   The rows of `config/sandbox.conf` still apply. All other values come from the new preset.

6. If step 5 shows `preset head not supported` or `unknown sandbox key`, the tools need a change for this game version.
   You can start the existing world in this state. It keeps its last settings file, and the log shows a `run: WARN` line.
   Do not run a season reset before the tools are correct, because a new world cannot start.

7. **pzuser**: Compare the start command with the new files, as in step 16 of the move.

   ```bash
   scripts/pzs run --print
   cat /home/pzuser/pzserver/ProjectZomboid64.json
   cat /home/pzuser/pzserver/start-server.sh
   ```

   The class path, the words of `vmArgs` and the library path agree.

8. **root**: Start the server and the timer.

   ```bash
   systemctl start zomboid-open.service zomboid-open-tick.timer
   systemctl is-active zomboid-open.service zomboid-open-tick.timer
   ```

   The last command prints `active` two times.

9. **pzuser**: Wait until `scripts/pzs rcon players` answers. Then examine the version and the settings.

   ```bash
   grep -m 1 'version=' /home/pzuser/Zomboid/server-console.txt
   scripts/pzs check --live
   ```

   You see the new version and `check: OK live matches week <N>`.

10. Join with a client. Remove the world copy after some days without a problem.

## Way back

This procedure starts the paid server again. With `server_name=zomboid-open`, the old world, the old settings file and the old
account database were never touched. You restore no data. The world of the open server also stays on the disk.

The move updated the game files. Nobody has tested the old world with the new game files. Step 7 gives you the old game files.

1. **root**: Stop the open server and its timer.

   ```bash
   systemctl disable --now zomboid-open.service zomboid-open-tick.timer
   systemctl stop zomboid-open-tick.service
   systemctl is-active zomboid-open.service zomboid-open-tick.timer
   ```

   The last command prints `inactive` two times. `failed` is also correct for the service.

2. **root**: Make sure that the mod folder of the open server is not there.

   ```bash
   ls -d /home/pzuser/pzserver/media/lua/server/ZomboidSeasons
   ```

   You see `No such file or directory`. If the folder exists (`mod=on`), move it away:

   ```bash
   mv /home/pzuser/pzserver/media/lua/server/ZomboidSeasons /home/pzuser/before-open/ZomboidSeasons-open
   ```

3. **root**: Move the old mod back.

   ```bash
   mv /home/pzuser/before-open/ZomboidSeasons /home/pzuser/pzserver/media/lua/server/ZomboidSeasons
   ls /home/pzuser/pzserver/media/lua/server/ZomboidSeasons/Main.lua
   ```

   The last command prints the path of the file.

4. **root**: Put the old start script back. The old unit uses it, and the game update can replace it.

   ```bash
   cp -a /home/pzuser/before-open/pzserver/start-server.sh /home/pzuser/pzserver/start-server.sh
   cmp /home/pzuser/before-open/pzserver/start-server.sh /home/pzuser/pzserver/start-server.sh && echo same
   ```

   You see `same`.

5. **root**: Start the old units.

   ```bash
   systemctl enable --now zomboid.socket zomboid.service
   systemctl is-active zomboid.socket zomboid.service
   ```

   The last command prints `active` two times.

6. **root**: Start the containers of the paid server.

   ```bash
   docker start zomboid-seasons zomboid-status
   docker ps --filter name=zomboid- --format '{{.Names}}'
   ```

   You see the two names. The backend sets `Open=false` again in its own settings file. Join with an old account as the last check.

7. **root**: Do this step only if the old server does not work with the new game files. It puts the old game files back.
   The clients must then use the same old game version.

   ```bash
   docker stop zomboid-seasons zomboid-status
   systemctl stop zomboid.service zomboid.socket
   mv /home/pzuser/pzserver /home/pzuser/pzserver-new
   cp -a /home/pzuser/before-open/pzserver /home/pzuser/pzserver
   systemctl start zomboid.socket zomboid.service
   docker start zomboid-seasons zomboid-status
   systemctl is-active zomboid.socket zomboid.service
   ```

   The last command prints `active` two times. The old mod is part of this copy.

If you changed `server_name` to `zomboid-seasons`, the old data is not untouched. Before step 5, restore `Server`, `db` and the
world from `/home/pzuser/before-open`.

To return to the open server, do steps 2, 3, 4 and 8 of the move again. For step 8, use a new target name.
If you did step 7 of the way back, also do steps 10, 11 and 16 of the move.
Then run `systemctl enable --now zomboid-open.service zomboid-open-tick.timer` as root.

## Client test list

Do these tests with a real client. Each item names the thing to look at. Items 1 to 6 decide if the server is really open.
"Document test" is the number of the test in the season settings document.

1. Join with a new name and a password, with no registration and no approval. Expected: you are in.
2. Join with an empty password. Expected: refused with the "password required" message.
3. Join again with the same name and a wrong password. Then do it from a second client. Expected: refused. The name stays with
   its first password.
4. Join with an unmodified client. Expected: no checksum kick (`mod=off`, `DoLuaChecksum=true`).
5. With Steam on, create a third name from one Steam account. Expected: refused (`MaxAccountsPerUser=2`).
6. Look at the in-game public list. Expected: the server shows as `PvP NO RULES Wildwest ...` (`Public=true`). Type `Wildwest` in the filter box.
7. Make a new character. Expected: it holds a water bottle, tinned beans and two bandages (`SpawnItems`).
8. Hit another player with a new character. Expected: damage, and no PVP switch on the screen (`PVP=true`,
   `SafetySystem=false`).
9. Claim a safehouse. Expected: refused before one game day survived, and accepted after it. A non-member can take loot from
   it (`SafehouseAllowLoot=true`). The claim is still there after you join again.
10. Use a molotov on a building with no claim. Expected: it burns (`NoFire=false`). Use one on a claimed safehouse. Expected: it
    does not burn (`SafehouseAllowFire=false`).
11. Destroy a wall of a safehouse that a different player claimed, with a sledgehammer. Expected: the wall breaks
    (`SledgehammerOnlyInSafehouse=false`).
12. Measure the day length. Expected: one game hour takes 2 minutes 30 seconds (`DayLength = 3`, `VERSION = 6`).
13. Leave the server empty for one real hour. Expected: the clock did not move (`PauseEmpty=true`). The hunger of a
    logged-out character did not change. No sleep option exists.
14. Use a throwaway copy with both shutoff days set to 1. Expected: power and water stop. Then set 28 and 36 again and make a
    new world (document test 2).
15. Compare the XP with a 1.0 server for the same exercise. Expected: three times the Strength and Fitness XP, and two times the
    Running XP (document test 3).
16. Look at a cleared area in week 5. Expected: it refills slowly. Look for runners in weeks 6 and 9. Expected: about 2% and 6%.
    Compare visited and unvisited areas (document tests 4 and 5).
17. Leave a generator, a crop and an animal alone overnight. Look at their state in the morning (document test 6).
18. Log in as `admin` with the password of the first start. Kick and ban a test account with `scripts/pzs rcon`, `kickuser` and
    `banuser`. Use `banid` with Steam on. Expected: the test account cannot join.
19. Join after a season reset. Expected: accounts and bans are still there, characters are gone, and the client map is fresh.
20. With `mod=on`, join with an unmodified client. Expected: you are in. The log shows one `kills top:` line per game day, after
    the first kill.
21. Restore an archive into a scratch folder with `sha256sum -c` and `tar -xzf`. Expected: both commands succeed
    (document test 7).
22. On the host, test systemd. Expected: `systemctl stop` saves and does not restart. `scripts/pzs stop` restarts. A reboot
    brings the server back. `systemctl --failed` shows no unit of this server.
