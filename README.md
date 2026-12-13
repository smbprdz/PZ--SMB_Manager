<p align="center">
  <img src=".github/logo.png" width="180" alt="SIMBAproduz">
</p>

<h1 align="center">SMB Manager</h1>

<p align="center">
  Mod organizer, save copies, error reader and statistics for Project Zomboid Build 42, plus admin tools for
  dedicated servers (SMB Manager Server).
</p>

<p align="center">
  <img alt="Version" src="https://img.shields.io/badge/version-0.2.1%20%2F%200.23.1-ff1b8d">
  <img alt="Game" src="https://img.shields.io/badge/Project%20Zomboid-42.22.2%20%7C%2042.23-3a3a3a">
  <img alt="Requires" src="https://img.shields.io/badge/requires-ZombieBuddy%202.3.4%2B-6a5acd">
  <img alt="License" src="https://img.shields.io/badge/license-GPL--3.0-2fb4ff">
  <a href="https://steamcommunity.com/sharedfiles/filedetails/?id=3799968843"><img alt="Steam Workshop" src="https://img.shields.io/badge/Steam%20Workshop-3799968843-1b2838"></a>
</p>

---

## What it does

The Workshop item has two mods:

**SMB Manager** (`SMB_Manager`, version 0.2.1), for every player:

- **Mods:** search by name, author or ID, filter, mark favorites, get a load order suggested from dependencies, see
  where active maps overlap, clear missing entries, and read Workshop dates and update notes on the same screen.
- **Save copies:** on the load screen, SAVE COPY keeps a copy of a solo save and LOAD COPY restores the copy you pick.
  SAVE in the solo pause menu saves without leaving the game.
- **Errors:** groups repeated errors from the game log, names the mod behind each one when it can, and copies a report
  to share.
- **Statistics:** lives, sessions, time played, distance, kills, weapons and skills, shown on the big digital clock.
- **Advanced audio:** volume per sound group or per single sound.
- **Server profiles:** in Host, copy your active mod list, load order, maps and spawn regions into a server profile, and
  optionally send the profile to your server over SSH.

**SMB Manager Server** (`SMB_ManagerServer`, version 0.23.1), for dedicated servers: player history and live view,
roles, notes, warnings, kicks and bans, a construction radar, vehicle and protection views, an event director, and a
protection that blocks some unauthorized cheat commands.

## Install

1. Install **[ZombieBuddy](https://steamcommunity.com/sharedfiles/filedetails/?id=3619862853)** and follow its
   [installation guide](https://github.com/zed-0xff/ZombieBuddy/blob/main/doc/Installation.md). ZombieBuddy is the
   open Java mod loader these mods run on.
2. Subscribe to **[SMB Manager](https://steamcommunity.com/sharedfiles/filedetails/?id=3799968843)** and enable
   `SMB_Manager`. Avoid running another mod manager alongside it.
3. Start the game. Before it loads `SMB_Manager.jar` for the first time, and again after every update, ZombieBuddy
   opens a window with the file's SHA-256. It should match the hash in [Verify it yourself](#verify-it-yourself).
   Click **Yes** to allow it. If you enabled the mod while the game was open, restart the game.

**Server admin tools:** enable `SMB_ManagerServer` on the dedicated server and on the clients. The server runs its
Java part, so install ZombieBuddy on the server as well (on Linux it is a `-javaagent` launch option, see its guide)
and add `ZombieBuddy`, `SMB_Manager` and `SMB_ManagerServer` to the mod list. ZombieBuddy does not run Java mods on
the server started by the in-game **Host** button yet; in that case the game says so and the audit trail and live
server panels stay off.

## How the Java part works

> **Java mods are not sandboxed.** A Java mod runs with the same access as the game itself. Read
> [A Note on Java Mods and Modding](https://projectzomboid.com/blog/news/2026/10/a-note-on-java-mods-and-modding/)
> from The Indie Stone before you install any Java mod, this one included. The full source is in this repository and
> you can rebuild both jars yourself.

Both mods use only what ZombieBuddy offers to every Java mod: a **`Main`** class that ZombieBuddy calls once at start
(it loads the game classes the patches change and checks that every method and field the mod needs exists),
**`@Patch`** classes that ZombieBuddy adds at the start or end of game methods, and **`@LuaMethod`** functions the
mod's Lua calls.

**`SMB_Manager.jar`** (client) patches only the game's digital clock, for the statistics pages and the frame counter:

| Game class | Methods |
|---|---|
| `zombie.ui.Clock` | `renderDisplay`, `onMouseDown`, `timeDigits` |

If the clock patch does not act, only the stats clock turns off and the game says so; the rest keeps working.

**`SMB_ManagerServer.jar`** (server) watches what players do, to record it in the history and to block some cheat
commands:

| Game class | Methods |
|---|---|
| `zombie.commands.CommandBase` | `Execute` |
| `zombie.core.BuildAction` | `perform` |
| `zombie.core.TradingManager` | `finishTrading`, `update` |
| `zombie.core.Transaction` | `updateItem` |
| `zombie.network.packets.BanUnbanUserActionPacket` | `processServer` |
| `zombie.network.packets.BuildActionPacket` | `processServer` |
| `zombie.network.packets.NetworkUserActionPacket` | `processServer` |
| `zombie.network.packets.SledgehammerDestroyPacket` | `processServer` |
| `zombie.network.packets.TradingUIAddItemPacket` | `processServer` |
| `zombie.network.packets.TradingUIRemoveItemPacket` | `processServer` |
| `zombie.network.packets.TradingUIUpdateStatePacket` | `processServer` |
| `zombie.network.packets.vehicle.VehicleEnterPacket` | `processServer` |
| `zombie.network.packets.vehicle.VehicleExitPacket` | `processServer` |
| `zombie.network.packets.vehicle.VehicleSwitchSeatPacket` | `processServer` |

If these patches stop acting while the server is up, the server tells the admins and prints it to the console.

### What it touches outside the game's memory

SMB Manager does more with files than most mods, so here is all of it.

**Network (client only):**

- **Workshop update notes.** It downloads the public changelog page
  `https://steamcommunity.com/sharedfiles/filedetails/changelog/<Workshop ID>` for the 8 most recently updated mods you
  are subscribed to, and for the mod you open in the details panel. It sends nothing but the Workshop ID in that
  address. The notes are cached in `Zomboid/Lua/SMB_Manager_WorkshopNotes.ini`.
- **Send over SSH (optional).** Only when you use it in a server profile, it runs the `ssh` and `scp` programs already
  on your PC. It copies only the files of the profile you picked, from the game's own server settings folder, to the
  address, user, port and folder you typed, and compares SHA-256 hashes before and after. It runs the restart command
  you typed only when you press restart. It uses `BatchMode=yes`, so it never asks for or stores a password: your SSH
  key must already be set up.
- Nothing else. SMB Manager Server has no network code of its own; it sends records to admins through the game's own
  multiplayer messages.

**Files the client writes, all under your `Zomboid` folder:**

- `Saves SMB/`: the save copies (SAVE COPY), with lock and transaction files so an interrupted copy or restore can be
  finished safely. LOAD COPY replaces the progress of that save.
- `SMB_Stats/`: statistics and their checkpoints.
- `SMB_ErrorLOG/`: the error records it builds from the game's `console.txt`.
- `Lua/`: the Workshop notes cache and mod preferences (through the game's own file functions).

**Files the server writes**, under the server's `Zomboid` folder: the audit history in `Lua/SMB_ManagerServer/Audit`
(with retention and exports) and, in `SMB_ErrorLOG/`, the error records it builds from `server-console.txt`.

**Reads:** the game's `console.txt` (client) or `server-console.txt` (server) for the error panels, mod folders and
`mod.info` files to name the mod behind an error, and Workshop install dates.

**Java reflection:** reads a few private game fields (for example the clock's alarm state and the map's visited
cells) and calls a few game getters on the server to name who did what. It does not change private game fields.

## Known limits

- Save copies are for solo play.
- The **Host** button does not run the SMB Manager Server side yet (see Install).
- Mods installed outside the Workshop must be copied to the server and clients by hand.
- Tested on Project Zomboid **42.22.2** and **42.23** with ZombieBuddy **2.3.4**.

## Verify it yourself

Both jars in `Contents/` can be rebuilt from `source/` and come out **byte-for-byte identical**:

| File | SHA-256 | Built by |
|---|---|---|
| `Contents/mods/SMB_Manager/42/media/java/SMB_Manager.jar` | `D9559DD493AD9C4E39C3D7F1ACBFE8CF43C9198105DD3A09CF78E43210FBC6C8` | `source/Tools/build_manager.py` |
| `Contents/mods/SMB_ManagerServer/42/media/java/SMB_ManagerServer.jar` | `FA7978F65325437BA2A9C2E8AEA1AEDC0C13CA66474478ACFEF3664F600C022B` | `source/Tools/build_manager.py` |

**What you need**

- Windows with Python 3.10 or newer
- [Microsoft Build of OpenJDK](https://learn.microsoft.com/java/openjdk/download) 25.0.4 (the script checks the
  SHA-256 of its `javac.exe` and `jar.exe`)
- `projectzomboid.jar` from Project Zomboid **42.22.2** (in the game folder), SHA-256
  `3C4A7C5F149D784758C6FB5F8FA85F3A21D572E38BC081400E89035F8120D287`
- `ZombieBuddy.jar` **2.3.4** (`mods/ZombieBuddy/libs/ZombieBuddy.jar` in the ZombieBuddy Workshop item), SHA-256
  `EB79B9876332010733A8E0D7CE4FE0377846059A9E28859029E2A0FB449F6CF2`

The script refuses other versions of those files, compiles each jar twice to make sure the bytes are the same, checks
that every class stays in the mod's own package and that nothing uses Instrumentation, class transformers, ASM or the
SMB Runtime, and compares both jars with the ones in `Contents/`.

**Command** (from the repository root)

```powershell
python -I .\source\Tools\build_manager.py --game-jar '<game folder>\projectzomboid.jar' `
  --zb-jar '<ZombieBuddy Workshop folder>\mods\ZombieBuddy\libs\ZombieBuddy.jar' `
  --jdk '<jdk-25.0.4>' --out .\out
```

It ends with `SAME_AS_CONTENTS` when the jars you built are identical to the ones players download.

## What's in each folder

```
Contents/                                  exactly what the Steam Workshop delivers (same bytes)
  mods/SMB_Manager/42/mod.info               requires ZombieBuddy, points to the jar and its package
  mods/SMB_Manager/42/media/java/            SMB_Manager.jar
  mods/SMB_Manager/42/media/lua/             the Manager screens, save copies, errors, statistics, audio, profiles
  mods/SMB_ManagerServer/42/mod.info         requires ZombieBuddy and SMB_Manager
  mods/SMB_ManagerServer/42/media/java/      SMB_ManagerServer.jar
  mods/SMB_ManagerServer/42/media/lua/       admin panels, history, roles, event director, Sandbox options
source/
  Development/manager/java/                  the Java source of SMB_Manager.jar
  Development/manager-server/java/           the Java source of SMB_ManagerServer.jar
  Tools/build_manager.py                     the build script above
```

## License

[GPL-3.0](LICENSE).

---

<p align="center">
  Made by <a href="https://simbaproduz.com">SIMBAproduz</a>
</p>
