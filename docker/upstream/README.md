# Upstream TrinityCore flavors

Images of **upstream** TrinityCore, not of ForeverCore, for the other flavors of
[blairham/ForeverDeploy](https://github.com/blairham/ForeverDeploy) (its `flavors/<flavor>/`):

| Flavor | TrinityCore branch | Login server | ECR repository |
|---|---|---|---|
| `retail` | `master` | bnetserver | `trinitycore-retail` |
| `cata-classic` | `cata_classic` | bnetserver | `trinitycore-cata-classic` |
| `wotlk-classic` | `wotlk_classic` (upstream's last commit is from 2025-07) | bnetserver | `trinitycore-wotlk-classic` |
| `wotlk-335` | `3.3.5` | authserver | `trinitycore-wotlk-335` |

They are built here because this repository already builds the Forever images and holds the role that pushes to the
deployment's ECR; the sources come from `TrinityCore/TrinityCore` at a pinned commit, so nothing of ForeverCore goes in.

- `flavors/<flavor>.env`: the pin. `TC_COMMIT` (a commit of `TC_BRANCH`), `TDB_URL` (the world database release the
  commit's `revision_data.h.in.cmake` names; the build stops if they disagree) and `IMAGE`.
- `Dockerfile`: the pinned sources, compiled with the data extractors, the TDB release, and a runtime image.
- `entrypoint.sh` (POSIX sh): writes `worldserver.conf`, `bnetserver.conf` or `authserver.conf` from the environment
  on every start, database names included (`AUTH_DB`, `CHARACTERS_DB`, `WORLD_DB`, `HOTFIXES_DB`), keeps the realm's
  row in the auth database's realm list, and starts the server. Its header lists every variable.
  `entrypoint.sh configure <server>` prints the generated settings (passwords masked) and stops.
- `extract.sh`: extracts the game data from a client mounted at `/wow` (`entrypoint.sh extract`).

## Build

The workflow **Upstream images** (`.github/workflows/upstream-images.yml`): Actions > Upstream images > Run
workflow, pick the flavor. It pushes `<IMAGE>:<the commit's first 12 characters>`. A pull request that touches this
folder builds `wotlk-335` without pushing.

On a machine with Docker (arm64 natively, or `--platform linux/arm64`), from the repository root:

```sh
f=docker/upstream/flavors/wotlk-335.env
docker build $(sed -nE 's/^(TC_BRANCH|TC_COMMIT|TDB_URL)=/--build-arg &/p' "$f") \
  --build-arg BUILD_JOBS=4 -t trinitycore-wotlk-335 docker/upstream
docker run --rm -e DB_PASSWORD=x trinitycore-wotlk-335 configure worldserver
```

## Moving a flavor to a newer commit

Set `TC_COMMIT` to the branch's newest commit, and `TDB_URL` to the release named by that commit's
`revision_data.h.in.cmake` (`DATABASE_FULL_DATABASE`). Run the workflow, then set the new tag in ForeverDeploy
(`flavors/<flavor>/versions.env` and the flavor's realms' `versions.env`).
