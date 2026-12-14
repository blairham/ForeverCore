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
| 8085 | worldserver | the game itself, once in the realm |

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

## Bots

The image builds the PlayerbotV2 bots into worldserver (`BOTS=1`, the default; `BOTS=0` for the plain server). Their
defaults come from `zz-forever-bots.conf` (about 220 roaming bots, auction house bot, bot raid tactics); every key is
documented in `src/modules/PlayerbotV2/conf/playerbot.conf.dist`. Change them with `Key = Value` lines in
`overrides/worldserver.conf`, which the entrypoint loads after the bots' file (e.g. `Playerbot.World.MaxBots = 100`
on a small machine). Count about 2.9 GB of RAM plus 4 MB per awake bot.

- **Shared database**: `mysql-init` creates `playerbot`; the worldserver imports its schema and data on the first start.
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
| `mysql-init/` | Creates the four databases and the TrinityCore user on the first MySQL start. |
| `overrides/` | Your config overrides (`*.example` to start from). |
| `scripts/` | `gen-certs.sh`, `pkt-dump.py`. |

Never commit `certs/`, `.env` or passwords; `certs/ca/forever_root_ca.crt` is the only public part (the launcher
needs it).

Not affiliated with or endorsed by Blizzard Entertainment. You need your own access to the game.
