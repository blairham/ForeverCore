# ForeverCore in Docker

Runs this ForeverCore checkout as a server for the **WoW Forever client (Classic 1.60.1)**: MySQL, `worldserver`
and `bnetserver` (Battle.net login over TLS), plus a one-shot extractor for the game data. The image is compiled
from the sources in this repository, so what you run is exactly what is checked out.

This is the `docker` branch of [blairham/ForeverCore](https://github.com/blairham/ForeverCore): Karrz1's
`forever-bots` branch (ForeverCore `forever` plus the PlayerbotV2 bots) plus this folder. Everything Docker-specific
lives in `docker/`, so merging `forever-bots` back in never conflicts with it.

The players' side (the launcher, and the account sign-up website that runs next to this server) is in
[blairham/ForeverCoreLauncher](https://github.com/blairham/ForeverCoreLauncher).

## Run the server

You need a Linux server with **Docker** and Docker Compose, 8 GB of RAM to build (4 GB to run), about 20 GB of disk,
and the game client (to extract its data). Everything runs from this folder:

```sh
git clone -b docker https://github.com/blairham/ForeverCore.git && cd ForeverCore/docker
cp .env.example .env               # passwords, PUBLIC_ADDRESS (public IP or DNS name), WOW_DIR, CLIENT_BUILD
./scripts/gen-certs.sh             # your own CA + server certificate (never share certs/ca/forever_root_ca.key)
docker compose build               # compiles ForeverCore, takes a while
docker compose run --rm extractor  # extracts the game data and the bots' navigation mesh into ./data
docker compose up -d
docker compose logs -f worldserver # the first start imports the database (a few minutes)
```

Cloning ForeverCore with `transfer.fsckObjects` on fails on a few old commits with malformed author lines; add
`-c fetch.fsck.badName=ignore -c fetch.fsck.badEmail=ignore` to the clone if it does.

### Ports

Forward these ports to the server on your router / firewall (**TCP only**, no UDP needed):

| Port | Service | What for |
|---|---|---|
| 1119 | bnetserver | Battle.net login (TLS) |
| 8081 | bnetserver | login REST API (launcher login, game login ticket) |
| 8085 | worldserver | the game itself, once in the realm (`WORLD_PORT`; one port per realm) |

Never expose MySQL (3306) or SOAP (7878): they stay on the internal `forever` Docker network, which the
ForeverCoreLauncher website joins.

### Accounts from the console

```sh
docker compose attach worldserver   # leave with Ctrl+P, Ctrl+Q
bnetaccount create mail@example.com Password
```

Or run the [ForeverCoreLauncher](https://github.com/blairham/ForeverCoreLauncher) website for open sign-up.

### Other ways to host it

- **Kubernetes (AWS EKS, or kind locally)**: [blairham/ForeverDeploy](https://github.com/blairham/ForeverDeploy) runs
  these images with Terraform and kustomize, and keeps every version and realm setting in one place.

## Several realms

One image runs any number of realms side by side: each realm is a worldserver with its own environment, and one
bnetserver logs players in to all of them through the shared `auth` database. Unset, every variable below keeps the
single realm this setup has always run, so an existing realm picks up a new image unchanged.

| Variable | Default | What it sets |
|---|---|---|
| `REALM_ID` | `70` | worldserver.conf `RealmID`; the `auth.realmlist` row the worldserver keeps and bnetserver updates |
| `REALM_TYPE` | `pve` | `pve`, `pvp`, `rp` or `rppvp`: worldserver.conf `GameType`, `realmlist.icon`, and the Classic ruleset the realm is listed under (`realmlist.contentSetId`, `Realm.CfgContentSetID`, `Realm.SuperDistrictID`) |
| `WORLD_PORT` | `8085` | worldserver.conf `WorldServerPort`, `realmlist.port`, and the port docker compose publishes |
| `AUTH_DB` | `auth` | the shared accounts and realm list (worldserver and bnetserver) |
| `CHARACTERS_DB` | `characters` | the realm's characters |
| `PLAYERBOT_DB` | `playerbot` | the bots' database (`Playerbot.SharedDatabase`); the entrypoint imports it into this name |
| `WORLD_DB` | `world` | world data: share it between realms or give each its own |
| `HOTFIXES_DB` | `hotfixes` | hotfix data, likewise |
| `AUTH_DB_HOST`, `AUTH_DB_PORT`, `AUTH_DB_USER`, `AUTH_DB_PASSWORD` | the `DB_` values | where the auth database is: another server's for a realm on a central login (below) |
| `AUTH_UPDATES` | `1`, or `0` when `AUTH_DB_HOST`/`PORT` differ from `DB_HOST`/`PORT` | whether this worldserver applies the auth updates (`Updates.EnableDatabases` 1) |
| `WORLD_UPDATES` | `1` | whether this worldserver applies the world and hotfixes updates (`Updates.EnableDatabases` 4 and 8). Realms sharing `WORLD_DB` and `HOTFIXES_DB` set `1` on one realm and `0` on the rest: started together, each applied the same files at once and crashed on the others' duplicate keys and deadlocks. A realm with `0` waits until both databases record every update file its image ships, then starts |
| `REALM_SECURITY` | unset (the row's value stays) | `realmlist.allowedSecurityLevel`: 0 player, 1 moderator, 2 game master, 3 administrator. bnetserver lists a realm only to accounts allowed in |

`REALM_TYPE`, with TrinityCore's `RealmType` (`src/server/shared/Realm/Realm.h`) and the Classic 1.60 rulesets
(`src/server/shared/Realm/Realm.cpp`): the client lists a realm under its ruleset, so the content set is what makes a
realm show up as PvP or Roleplay.

| `REALM_TYPE` | `GameType` / icon | content set (ruleset) | super district |
|---|---|---|---|
| `pve` | 0 (`REALM_TYPE_NORMAL`) | 137 (Normal) | 2 |
| `pvp` | 1 (`REALM_TYPE_PVP`) | 136 (PvP) | 1 |
| `rp` | 6 (`REALM_TYPE_RP`) | 138 (Roleplay) | 3 |
| `rppvp` | 8 (`REALM_TYPE_RPPVP`) | 138 (Roleplay; Classic has no RP-PvP ruleset) | 3 |

At every start the worldserver adds its realm to `auth.realmlist` when the row is missing (with `REALM_NAME`,
`PUBLIC_ADDRESS` and the first realm's build, `Region` and `Battlegroup`), and sets its port, icon and content set.
When `PUBLIC_ADDRESS` is in its environment (the entrypoint then sets `REALM_PUBLIC`) it also keeps the realm's name
and addresses current; bnetserver still does that for its own `REALM_ID`. `GameType` and the rest in `overrides/worldserver.conf` still win over all of this.

A second realm needs:

- **Its own databases**: `mysql-init` creates the default ones on the first MySQL start only. For another realm, as
  root: `CREATE DATABASE characters_pvp; GRANT ALL ON characters_pvp.* TO 'trinity'@'%';` and the same for its
  `playerbot` database (and `world`/`hotfixes` when it has its own). The worldserver fills them on its first start: the
  updater's auto-setup imports the base schema and the database release into empty databases of any name.
- **A different `REALM_ID`, `REALM_NAME` and `WORLD_PORT`**: realm names are unique in `realmlist`. Avoid ids 71 to 73: the
  auth update `2026_10_23_00_auth_remove_unused_ruleset_realms.sql` deletes them whenever it runs.
- **Its own worldserver service** with that environment, its own published `WORLD_PORT`, and its own `logs` and `bridge`
  volumes; the game data can be shared read-only.
- On an `auth` database still empty, the first worldserver to start creates realm 70; a realm with another id adds its
  row on its next start.

### Central login

Like Battle.net, one bnetserver and one `auth` database can log players in to every realm, wherever each realm runs: a
realm on another machine (a local test realm, say) keeps its own characters, world, hotfixes and bots databases and
points only `AUTH_DB_HOST` (and the other `AUTH_DB_` variables) at the login's database. Such a realm:

- registers itself in the login's `realmlist` at start (the same `register_realm` as above), and its worldserver marks it
  online and offline there, so the login lists it while it runs;
- applies **no** auth updates: the realm that runs with the login owns the auth schema, so a test build never migrates
  the shared accounts (`AUTH_UPDATES=1` overrides this). The client builds of `CLIENT_BUILD` must therefore already be
  accepted by the login (its own `CLIENT_BUILD`);
- should set `REALM_SECURITY` when it is not for everyone: `REALM_SECURITY=3` shows it to administrators alone, and
  bnetserver leaves it out of every other account's realm list. The level is the account's for all realms
  (`account_access.RealmID` -1), the only one bnetserver reads;
- shares the login's bot accounts: a bot pool account another realm created is adopted rather than recreated, so its
  characters on this realm sit on the same account, as a player's do.

**How a player reaches a realm.** bnetserver re-reads `realmlist` every `RealmsStateUpdateDelay` seconds (10), so a
realm that registers appears, and one that stops reads offline, with no bnetserver restart. The game's realm list,
and the launcher's login reply (`"realms"`), show each realm the account's level for all realms allows. The launcher
sends the realm picked behind the login ticket (`<ticket>-<realm id>`), and bnetserver hands the game that row's
`address` (or `localAddress` for a client inside `localSubnetMask`) and `port`, so the game connects straight to that
realm's worldserver. A pick the account may not enter, or a realm that is offline, falls back to the usual choice.

**Taking a realm away.**

- *For maintenance*: stop its worldserver. The row stays and reads offline: listed, but nobody can join.
- *From players*: `REALM_SECURITY=3` (or `UPDATE realmlist SET allowedSecurityLevel=3 WHERE id=<id>`): administrators
  alone see it from bnetserver's next refresh.
- *For good*: stop its worldserver, then `DELETE FROM realmlist WHERE id=<id>` on the login's auth database. Its
  characters stay in its own databases; `realmcharacters` and `account_last_played_character` rows for it are unused
  and can be deleted too. Starting a worldserver with that `REALM_ID` again adds the row back.

## Bots

The image builds the PlayerbotV2 bots into worldserver (`BOTS=1`, the default; `BOTS=0` for the plain server). Their
defaults come from `zz-forever-bots.conf` (about 220 roaming bots, auction house bot, bot raid tactics); every key is
documented in `src/modules/PlayerbotV2/conf/playerbot.conf.dist`. Change them with `Key = Value` lines in
`overrides/worldserver.conf`, which the entrypoint loads after the bots' file (e.g. `Playerbot.World.MaxBots = 100`
on a small machine). Count about 2.9 GB of RAM plus 4 MB per awake bot.

- **Shared database**: `mysql-init` creates `playerbot` (`PLAYERBOT_DB`); the worldserver imports its schema and data on
  the first start.
  On a MySQL volume created before the bots, create it once as root:
  `CREATE DATABASE playerbot; GRANT ALL ON playerbot.* TO 'trinity'@'%';`
- **Commanding bots** (`/fb` window, `.bot` commands) needs a GM account: in the worldserver console,
  `account set gmlevel <account> 3 -1`. Hired bots (Sellsword Captains beside innkeepers) work for everyone.
- **Add-ons**: players need `ForeverBots` (and its companions) in `_forever_/Interface/AddOns`; the image carries the
  matching ones in `/opt/trinitycore/addons`.
- **Bot chat** (`BOT_BRIDGE=1`, the default): the `bot-bridge` service runs Karrz1's bot bridge
  (`src/modules/PlayerbotV2/BOT_BRIDGE.md`): players talk to bots and bots answer and act through a language model on an
  OpenAI-style service, `BOT_BRIDGE_URL` with model `BOT_BRIDGE_MODEL` (default: Ollama on the Docker host, model
  `forevercore-bots`, which the ForeverCoreLauncher launcher's Bots tab sets up). Without a reachable model the bots
  answer with fixed lines. `BOT_SWEARING=1` lets them swear (rude words only).

- **Navigation mesh**: world bots are only placed where `data/mmaps` exists, and pathfinding (`MMAP_PATHFINDING=1`)
  uses it. The extractor generates it by default (`EXTRACT_MMAPS=1`; it adds a while to the extraction). An install
  extracted without it: `docker compose run --rm -e MMAPS_ONLY=1 extractor` (no client needed), then restart the
  worldserver. Without it the worldserver log warns at start.

## Good to know

- **Client builds**: set `CLIENT_BUILD` in `.env` to builds newer than the code knows (comma-separated); the build
  number is in the client's `.build.info` (`1.60.1.<build>`).
- **Config overrides**: `Key = Value` lines in `overrides/worldserver.conf` or `overrides/bnetserver.conf`.
- **Update**: merge Karrz1's `forever-bots` branch into `docker`, then
  `docker compose build && docker compose up -d`; new SQL updates are applied on start.
- **Server fixes** go in the source tree as ordinary commits (`sql/custom/...`, `src/...`), not as patches.
- **Packet logs**: `PACKET_LOG=1` in `.env`, then `scripts/pkt-dump.py` reads them.
- The CascLib tweak in the `Dockerfile` lets the extractor read a client mounted read-only.

## Files

| Path | What it is |
|---|---|
| `Dockerfile` | Compiles worldserver, bnetserver and the extractors from the repository root; downloads the Forever database release. |
| `docker-compose.yml`, `.env.example` | mysql, worldserver, bnetserver, extractor (profile `tools`). |
| `entrypoint.sh` | Writes the configs from the environment at start, marks the realm online. |
| `extract.sh` | Game data extraction (maps, vmaps, and the mmaps navigation mesh; `MMAPS_ONLY=1` for the mesh alone). |
| `mysql-init/` | Creates the databases (named by the `*_DB` variables) and the TrinityCore user on the first MySQL start. |
| `tests/entrypoint_test.sh` | Checks the realm settings the entrypoint writes (`bash docker/tests/entrypoint_test.sh`, no database needed). |
| `overrides/` | Your config overrides (`*.example` to start from). |
| `scripts/` | `gen-certs.sh`, `pkt-dump.py`. |

Never commit `certs/`, `.env` or passwords; `certs/ca/forever_root_ca.crt` is the only public part (the launcher
needs it).

Not affiliated with or endorsed by Blizzard Entertainment. You need your own access to the game.
