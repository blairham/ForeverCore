# Running the ForeverCore server in a local kind cluster

An alternative to `docker compose up`: run the server (MySQL, worldserver, bnetserver) in a local
[kind](https://kind.sigs.k8s.io) Kubernetes cluster. Same image, same data and certs. Commands run from `docker/`.

The account sign-up website is in [blairham/ForeverCoreClient](https://github.com/blairham/ForeverCoreClient); its
`k8s/` adds it to this cluster and namespace.

## Prerequisites

- Docker/Colima, `kind`, and `kubectl`.
- The server image built locally: `docker compose build` (produces `forever-trinitycore:latest`).
- Extracted game data and your certificates on the host (as for compose):
  `./scripts/gen-certs.sh` and `docker compose run --rm extractor` (which also builds the bots' navigation mesh,
  `data/mmaps`; without it no world bots are placed).

## 1. Create the cluster

Edit the two `hostPath` lines in `kind-cluster.yaml` to point at your extracted `data/` and `certs/`
directories, then:

```sh
kind create cluster --config k8s/kind-cluster.yaml
```

This maps the game ports (1119, 8081, 8085) and the website port (8088, used once ForeverCoreClient's website is
deployed) from the host into the cluster, and mounts your data/certs into the node at `/forever/data` and
`/forever/certs` (read-only).

## 2. Load the image into the cluster

kind nodes don't see your local Docker images until you load them:

```sh
kind load docker-image forever-trinitycore:latest --name wow-forever
```

## 3. Secrets, config, and deploy

```sh
kubectl --context kind-wow-forever create namespace forever

# passwords (use the same ones your compose .env has, or new random ones)
kubectl --context kind-wow-forever -n forever create secret generic forever-secrets \
  --from-literal=MYSQL_ROOT_PASSWORD="$(openssl rand -hex 16)" \
  --from-literal=DB_PASSWORD="$(openssl rand -hex 16)"

# the MySQL init script and the config overrides
kubectl --context kind-wow-forever -n forever create configmap mysql-init --from-file=mysql-init/01-trinity.sh
kubectl --context kind-wow-forever -n forever create configmap overrides   --from-file=overrides/

kubectl --context kind-wow-forever -n forever apply -f k8s/forever.yaml
```

The first worldserver start imports the world DB and the bots' `playerbot` DB (a few minutes): watch
`kubectl --context kind-wow-forever -n forever logs -f deploy/worldserver`.

## Play

The game ports are on `127.0.0.1` (1119/8081/8085), same as compose, so the launcher works unchanged
(the hosts entry `trinity.actual.battle.net -> 127.0.0.1` and the trusted CA still apply). Without the website,
create accounts from the worldserver console (`kubectl attach -it deploy/worldserver`, then
`bnetaccount create mail@example.com Password`).

## Bots

The image has the PlayerbotV2 bots built in (see `../README.md`, "Bots").

- **A MySQL volume from before the bots** has no `playerbot` database (`mysql-init` only runs on an empty volume).
  Create it once, then restart the worldserver, which imports it:
  ```sh
  kubectl --context kind-wow-forever -n forever exec mysql-0 -- sh -c \
    'mysql -uroot -p"$MYSQL_ROOT_PASSWORD" -e "CREATE DATABASE IF NOT EXISTS playerbot; GRANT ALL ON playerbot.* TO \`trinity\`@\`%\`;"'
  ```
- **Bot settings**: `Key = Value` lines in `overrides/worldserver.conf` (the `overrides` ConfigMap), then
  `kubectl rollout restart deploy/worldserver`.
- **Bot chat**: the worldserver pod has a `bot-bridge` sidecar (image `forever-bot-bridge:latest`, built with
  `docker build --target bot-bridge -f docker/Dockerfile -t forever-bot-bridge .` from the repository root and `kind load`ed like the server image). It asks
  `BOT_BRIDGE_URL` / `BOT_BRIDGE_MODEL` in `forever-env`: by default the Mac's Ollama at `host.lima.internal:11434`
  (reaches the Mac's 127.0.0.1, so Ollama needs no `OLLAMA_HOST` change), model `forevercore-bots`, which the
  launcher's Bots tab creates. Bots keep their personas and memories in the `bot-bridge` volume.

## Notes

- `forever-env` in `forever.yaml` carries the non-secret settings (CLIENT_BUILD, REALM_NAME,
  PUBLIC_ADDRESS=127.0.0.1, …); edit it there. The website reads it too.
- The realm is marked online by the entrypoint (`update_realmlist` sets `flag=0`), and the `realm-keep-online`
  CronJob re-sets it every minute; if you ever see "No realms available", check the worldserver came up and
  `auth.realmlist.flag` is 0.
- Updating server code/SQL: rebuild the image from the `docker` branch, `kind load` it, and
  `kubectl rollout restart deploy/worldserver` — the updater applies new `sql/custom` files on start.
