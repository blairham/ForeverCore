# Running the ForeverCore server in Kubernetes

An alternative to `docker compose up`: the server (MySQL, worldserver, bnetserver) in Kubernetes, with kustomize.
Same image, same entrypoint. Commands run from `docker/`.

| Path | What it is |
|---|---|
| `base/` | MySQL, worldserver, bnetserver, their in-cluster Services, `forever-env`, the realm-keep-online CronJob. Not applied on its own: an overlay says where the game data and certificates come from and how players connect. |
| `overlays/kind/` | A local [kind](https://kind.sigs.k8s.io) cluster on the Mac (hostPath data/certs, NodePorts, bot-bridge sidecar). Renders exactly what the former `forever.yaml` did. |
| `overlays/eks/` | AWS EKS, created by `../terraform` (EBS volumes, data synced from S3, certs from a Secret, one NLB). |
| `kind-cluster.yaml` | The kind cluster itself. |

The account sign-up website is in [blairham/ForeverCoreClient](https://github.com/blairham/ForeverCoreClient); its
`k8s/` adds it to the same cluster and namespace, with the same two overlays.

Both overlays expect two things created with kubectl rather than by kustomize: the `mysql-init` ConfigMap (the
MySQL init script) and the `overrides` ConfigMap (`Key = Value` lines for the server's configs), which the website's
admin API edits in place, so no manifest owns its contents.

# Local kind cluster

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

kubectl --context kind-wow-forever apply -k k8s/overlays/kind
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
- **Bot chat** (kind only): the worldserver pod has a `bot-bridge` sidecar (image `forever-bot-bridge:latest`, built
  with `docker build --target bot-bridge -f docker/Dockerfile -t forever-bot-bridge .` from the repository root and
  `kind load`ed like the server image). It asks `BOT_BRIDGE_URL` / `BOT_BRIDGE_MODEL` in `forever-env`: by default
  the Mac's Ollama at `host.lima.internal:11434` (reaches the Mac's 127.0.0.1, so Ollama needs no `OLLAMA_HOST`
  change), model `forevercore-bots`, which the launcher's Bots tab creates. Bots keep their personas and memories in
  the `bot-bridge` volume.

## Notes

- `forever-env` carries the non-secret settings (CLIENT_BUILD, REALM_NAME, PUBLIC_ADDRESS=127.0.0.1, …): the shared
  ones in `base/forever-env.yaml`, the kind-only ones (the bot bridge) in `overlays/kind/forever-env.yaml`. The
  website reads it too, and its admin API patches it in place; a later `kubectl apply -k` puts the keys the
  manifests set back to their manifest values.
- The realm is marked online by the entrypoint (`update_realmlist` sets `flag=0`), and the `realm-keep-online`
  CronJob re-sets it every minute; if you ever see "No realms available", check the worldserver came up and
  `auth.realmlist.flag` is 0.
- Updating server code/SQL: rebuild the image from the `docker` branch, `kind load` it, and
  `kubectl rollout restart deploy/worldserver` — the updater applies new `sql/custom` files on start.
- Coming from `kubectl apply -f k8s/forever.yaml`: `apply -k k8s/overlays/kind` produces the same objects, so it
  updates them in place.

# AWS EKS

The cluster, its add-ons, ECR, the data bucket, the Elastic IPs and (optionally) DNS come from `../terraform`; read
its README first. What runs differs from kind in these ways:

| | kind | EKS |
|---|---|---|
| Images | `kind load`ed `:latest` | ECR, `<commit sha>` tags pushed by the Images workflow (`.github/workflows/images.yml`) |
| MySQL | 10 Gi, kind's local-path | 20 Gi gp3 EBS (`gp3-mysql`: Retain, snapshotted daily) |
| Game data | hostPath of the Mac's `data/` | 20 Gi gp3 volume `game-data`, filled from the private S3 bucket by the `game-data-sync` Job |
| Certificates | hostPath of the Mac's `certs/` | Secret `forever-certs` |
| Game ports | NodePorts mapped to 127.0.0.1 | one internet-facing NLB on two Elastic IPs (Service `game`) |
| Bots | bot-bridge sidecar + the Mac's Ollama | built-in lines: `BOT_BRIDGE=0`, no sidecar, no model |
| Resources | none set | sized for two t4g.large nodes (below) |

## First-time bring-up

Run from `docker/` unless noted; `forever` is the kube context the kubeconfig command below creates.

1. **Infrastructure**: `cd terraform && terraform init && terraform apply` (terraform README). About 15-20 minutes.
2. **kubeconfig**: run the command `terraform output -raw kubeconfig_command` prints, then
   `kubectl --context forever get nodes` (two Ready arm64 nodes).
3. **Game data to S3**: upload the extracted `data/` folder (dbc, gt, maps, vmaps, cameras and mmaps) to the
   `data/` prefix of the private bucket, with your own credentials:
   `aws s3 sync ./data s3://$(terraform -chdir=terraform output -raw data_bucket)/data --profile <profile>`.
   It is ~2 GB and derived from the game client: it goes only to this private bucket, never into an image, a
   repository or anything public.
4. **Namespace, secrets and config**:
   ```sh
   kubectl --context forever create namespace forever
   kubectl --context forever -n forever create secret generic forever-secrets \
     --from-literal=MYSQL_ROOT_PASSWORD="$(openssl rand -hex 16)" \
     --from-literal=DB_PASSWORD="$(openssl rand -hex 16)"
   # the server certificate and key, and the CA certificate (never the CA's private key)
   kubectl --context forever -n forever create secret generic forever-certs \
     --from-file=forever.cert.pem=certs/forever.cert.pem \
     --from-file=forever.key.pem=certs/forever.key.pem \
     --from-file=forever_root_ca.crt=certs/ca/forever_root_ca.crt
   kubectl --context forever -n forever create configmap mysql-init --from-file=mysql-init/01-trinity.sh
   kubectl --context forever -n forever create configmap overrides   --from-file=overrides/
   ```
   Keep the passwords somewhere safe (a password manager): they exist only in this Secret and in the MySQL volume.
5. **Images**: in GitHub, set the repository variables `AWS_ECR_PUSH_ROLE_ARN` (`terraform output -raw
   github_actions_role_arn`) and `AWS_ACCOUNT_ID` (`terraform output -raw aws_account_id`), then run Actions >
   Images on the `docker` branch (it also runs on every push to `docker` that touches the server). It builds
   `docker/Dockerfile` with plain `docker build` on a native arm64 runner and pushes `forever-trinitycore:<sha>` and
   `forever-bot-bridge:<sha>` (the bridge is not used on EKS, but stays available).
6. **Overlay parameters**:
   ```sh
   terraform -chdir=terraform output -raw eks_params_env > k8s/overlays/eks/params.env   # git-ignored
   ```
   and in `k8s/overlays/eks/kustomization.yaml` set the image `newName` to your registry
   (`terraform -chdir=terraform output -raw ecr_registry`) and `newTag` to the commit the workflow pushed.
   `params.env` holds the realm address, the two Elastic IP allocations and the bucket name; it is git-ignored so
   your account's identifiers stay out of the public repository (the registry in `newName` names your account ID
   too; keep that edit local if you prefer).
7. **Deploy**: `kubectl --context forever apply -k k8s/overlays/eks`. Then watch:
   ```sh
   kubectl --context forever -n forever get pods -w
   kubectl --context forever -n forever logs -f job/game-data-sync
   kubectl --context forever -n forever logs -f deploy/worldserver   # first start imports the databases (minutes)
   kubectl --context forever -n forever get svc game                 # the NLB, on your Elastic IPs
   ```
8. **Website**: ForeverCoreClient `k8s/README.md`, "AWS EKS" (then `website_alb_ready = true` and a second
   `terraform apply` for the website's DNS records).
9. **Launcher**: build it with `FOREVER_SERVER_ADDRESS` = `terraform output -raw game_address` and
   `FOREVER_WEBSITE` = `https://<domain>` (ForeverCoreClient `README.md`).

## How the realm address works

Three addresses matter, and only one of them is chosen by this deployment:

- **`PUBLIC_ADDRESS`** (`forever-env`, from `params.env`): the entrypoint writes it into `auth.realmlist.address`
  (`update_realmlist` in `entrypoint.sh`). It is `game.<domain>` when terraform has a domain, else the first
  Elastic IP. **A host name works**: the column is a `varchar(255)`, and bnetserver resolves it itself, every
  `RealmsStateUpdateDelay` (10 s) — `RealmList::UpdateRealms` passes each address column through
  `Trinity::Net::Resolver::ResolveAll` (`src/server/shared/Realm/RealmList.cpp`, ~line 131), and hands the client
  one of the resulting IPs, never the name (`Realm::GetAddressForClient`, `src/server/shared/Realm/Realm.cpp`;
  `RealmList::JoinRealm` puts `address.to_string()` in the join ticket). If the name does not resolve, the realm is
  dropped from the list ("Could not resolve any address for realm", RealmList.cpp ~line 144) and the worldserver
  refuses to start (`src/server/worldserver/Main.cpp` ~line 339), so the name depends on the cluster's DNS reaching
  Route 53; with the Elastic IP literal instead, nothing is resolved. Both work; the name lets the address follow
  the record. game.<domain> has both Elastic IPs; a client gets the first one bnetserver resolved
  (`SelectAddressForClient`, `src/common/network/IpNetwork.cpp`: the first external IPv4), and either one reaches
  the NLB.
- **`trinity.actual.battle.net`** (LoginREST): bnetserver sends clients this *name* for the login portal
  (`LoginRESTService::GetHostnameForClient`, `src/server/bnetserver/REST/LoginRESTService.cpp`; External and
  LocalAddress are both this name in `entrypoint.sh`), and the launcher's hosts entry points it at
  `FOREVER_SERVER_ADDRESS` (the launcher resolves a name to its IPv4 first). bnetserver only has to resolve the
  name at start, which the pod's `hostAliases` (127.0.0.1) covers; the IP there is never sent to anyone.
- **The NLB**: one Service `game` (`overlays/eks/game-lb.yaml`), internet-facing, IP targets, the client's address
  preserved, cross-zone on, TCP 1119/8081 to bnetserver and 8085 to worldserver (named target ports, so each port
  only has the pod that serves it), on the two Elastic IPs from terraform. The Elastic IPs are terraform's, not the
  NLB's: they survive the Service or the NLB being recreated, so `PUBLIC_ADDRESS`, DNS and every launcher stay
  valid until `terraform destroy`.

The client's real address matters because bnetserver compares it with its own networks to choose between the realm's
`address` and `localAddress` (`SelectAddressForClient`); a player's public IP is never in the pod's networks, so they
always get the public address.

## Game data sync

`overlays/eks/game-data.yaml`: a 20 Gi gp3 volume `game-data`, a ServiceAccount `game-data-sync` (the only one
terraform's Pod Identity association gives the bucket's read role), and a Job that runs
`aws s3 sync s3://<bucket>/data/ /data/ --delete` with the AWS CLI image. `aws s3 sync` copies only files that are
missing or changed (size/time), so a re-run with nothing new is a listing. It refuses to run against an empty
prefix (so `--delete` never wipes the volume), checks dbc/maps/vmaps arrived, warns when mmaps is missing, and
writes `/data/.forever-data-synced`. The worldserver pod has no AWS credentials: its `wait-for-data` init container
waits for that marker. The volume is ReadWriteOnce, which several pods can share only on one node, so the Job
requires worldserver's node (pod affinity); worldserver's pod exists and waits from the first apply, so the Job
always finds it. (If the worldserver is scaled to 0 from the admin API, a new sync Job stays Pending until it is
back.)

New data (a new client build): upload it to the bucket again, then
```sh
kubectl --context forever -n forever delete job game-data-sync --ignore-not-found
kubectl --context forever apply -k k8s/overlays/eks
kubectl --context forever -n forever rollout restart deploy/worldserver
```
(A finished Job deletes itself after an hour, so after that a plain `apply -k` re-runs the sync.)

## Node sizing

Two t4g.large (2 Graviton vCPU, 8 GiB each, ~7 GiB allocatable after kubelet and system reservations):

| Pod | Requests | Memory limit | Why |
|---|---|---|---|
| worldserver | 1 CPU, 4 Gi | 5 Gi | ~3.8 GB with ~220 bots (`Playerbot.World.MaxBots`); no CPU limit, so bot bursts are not throttled |
| mysql | 250m, 1 Gi | 1.5 Gi | 512 MB InnoDB buffer pool plus connections |
| bnetserver | 100m, 128 Mi | 512 Mi | small |
| web (ForeverCoreClient) | 50m, 128 Mi | 512 Mi | small |
| game-data-sync, realm-keep-online | small | | short-lived |

Plus the system pods (VPC CNI, kube-proxy, CoreDNS, EBS CSI, Pod Identity agent, the load balancer controller),
~0.6 GiB per node. Everything would just fit on one node, with no room for a node replacement; two keep
worldserver and MySQL apart (preferred anti-affinity) so they do not share one node's CPU credits, and give one node
per AZ. t4g is burstable (30 % baseline per vCPU, "unlimited" credits by default): a busy realm that keeps the
worldserver above baseline pays $0.04 per vCPU-hour of surplus; if that becomes the norm, `m7g.large` (same memory,
no credits) is the next step. More bots means more memory: raise `node_instance_type` (t4g.xlarge, 16 GiB) and the
worldserver limits together.

## Backups

The MySQL volume (accounts, characters, the bots' database) is on the `gp3-mysql` StorageClass, which tags it
`forever-backup=daily`; terraform's Data Lifecycle Manager policy (`terraform/backup.tf`) snapshots every volume with
that tag at 05:00 UTC and keeps 7. Chosen over AWS Backup (a vault and plan for one volume) and a mysqldump CronJob
(another image, IAM role and bucket path): no pod, nothing to run. Snapshots are crash-consistent, which InnoDB
recovers from like a power cut. The StorageClass is `Retain`, so deleting the claim (or the StatefulSet) keeps the
volume.

Restore from a snapshot: create a volume from it in the same AZ, then a PersistentVolume for it (`csi.driver:
ebs.csi.aws.com`, `volumeHandle: vol-...`, `storageClassName: gp3-mysql`) pre-bound to the claim `data-mysql-0`;
delete the StatefulSet pod's old claim first (`kubectl scale statefulset mysql --replicas=0`, delete the PVC, apply
the PV and a PVC `data-mysql-0` with `volumeName`, scale back to 1).

A portable copy (for moving to another server or compose), any time:
```sh
kubectl --context forever -n forever exec mysql-0 -- sh -c \
  'mysqldump -uroot -p"$MYSQL_ROOT_PASSWORD" --single-transaction --databases auth characters playerbot' > forever-backup.sql
```

## Updating

- Server code/SQL: push to `docker` (the Images workflow pushes `<sha>`), set `newTag`, `kubectl apply -k
  k8s/overlays/eks`. The worldserver's updater applies new `sql/custom` files on start.
- Settings: as on kind, `forever-env` and `overrides` (or the website's admin API). Keep `BOT_BRIDGE` at 0 on EKS:
  there is no bridge sidecar to answer the bots.

## Teardown

The NLB and ALB belong to Kubernetes, not terraform: delete them first, or terraform cannot remove the subnets.
```sh
kubectl --context forever -n forever delete ingress web --ignore-not-found     # the website's ALB
kubectl --context forever -n forever delete svc game                           # the game NLB
kubectl --context forever delete namespace forever                             # pods and claims
```
The MySQL volume is `Retain`: it survives the namespace and keeps costing ~$1.60/month until you delete it (EC2 >
Volumes, tag `forever-backup=daily`), as do its snapshots. Then `terraform destroy` (terraform README).
