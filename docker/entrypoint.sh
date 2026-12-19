#!/bin/bash
# Generates bnetserver.conf / worldserver.conf from the .dist files on every start
# (same keys as contrib/linux/configure_server.sh), then starts the requested server.
#
# Usage: entrypoint.sh worldserver|bnetserver|<any command>
set -euo pipefail

ROOT=/opt/trinitycore
ETC="$ROOT/etc"
CERTS="$ROOT/certs"
OVERRIDES="$ROOT/overrides"

: "${DB_HOST:=mysql}"
: "${DB_PORT:=3306}"
: "${DB_USER:=trinity}"
: "${DB_PASSWORD:?DB_PASSWORD must be set}"
: "${REALM_LOCAL_ADDRESS:=127.0.0.1}"
: "${REALM_LOCAL_SUBNET_MASK:=255.255.255.0}"
: "${REALM_NAME:=Forever}"
: "${LOGIN_HOSTNAME:=trinity.actual.battle.net}"

# One image, several realms side by side: everything that tells one realm from another comes from the environment.
# The defaults are the single realm this image has always run (realm 70, PvE, port 8085, the standard database names).
#   REALM_ID      auth.realmlist id, worldserver.conf RealmID
#   REALM_TYPE    pve | pvp | rp | rppvp: GameType, realmlist icon and the Classic ruleset (realm_type_settings below)
#   WORLD_PORT    worldserver.conf WorldServerPort and the realmlist row's port (what the client connects to)
#   AUTH_DB       shared by every realm of a flavor (accounts, the realm list)
#   CHARACTERS_DB, PLAYERBOT_DB    one per realm
#   WORLD_DB, HOTFIXES_DB          shared or one per realm
# REALM_PUBLIC is set when PUBLIC_ADDRESS came from the environment: then the worldserver also keeps the realm's name and
# addresses in auth.realmlist current (the only way a realm other than bnetserver's REALM_ID gets them).
REALM_PUBLIC="${PUBLIC_ADDRESS:+1}"
: "${PUBLIC_ADDRESS:=127.0.0.1}"
: "${REALM_ID:=70}"
: "${REALM_TYPE:=pve}"
: "${WORLD_PORT:=8085}"
: "${AUTH_DB:=auth}"
: "${CHARACTERS_DB:=characters}"
: "${WORLD_DB:=world}"
: "${HOTFIXES_DB:=hotfixes}"
: "${PLAYERBOT_DB:=playerbot}"

# Central login: the auth database may live on another server than the realm's own databases (one bnetserver and one
# auth database for every realm, local test realms included). AUTH_DB_HOST/PORT/USER/PASSWORD default to the DB_ ones.
# A realm whose auth database is elsewhere (AUTH_DB_HOST differs from DB_HOST) leaves that database to its owner: it
# applies no auth updates (Updates.EnableDatabases without 1), so a test build never migrates the shared accounts.
# AUTH_UPDATES=1/0 overrides that.
: "${AUTH_DB_HOST:=$DB_HOST}"
: "${AUTH_DB_PORT:=$DB_PORT}"
: "${AUTH_DB_USER:=$DB_USER}"
: "${AUTH_DB_PASSWORD:=$DB_PASSWORD}"
if [ -z "${AUTH_UPDATES:-}" ]; then
    if [ "$AUTH_DB_HOST" = "$DB_HOST" ] && [ "$AUTH_DB_PORT" = "$DB_PORT" ]; then AUTH_UPDATES=1; else AUTH_UPDATES=0; fi
fi
# WORLD_UPDATES: whether this worldserver applies the world and hotfixes updates (Updates.EnableDatabases 4 and 8).
# Realms that share WORLD_DB and HOTFIXES_DB leave them to one realm of the group (WORLD_UPDATES=1, the default): started
# together, each applied the same files at once and failed on the others' duplicate keys and deadlocks, restarting until
# one had applied them all. A realm with WORLD_UPDATES=0 starts only once both databases hold every update file its own
# image ships (wait_world_updates), so it never runs against a world older than its build.
: "${WORLD_UPDATES:=1}"
# SOURCE_DIR: the source tree in the image, which the updater's include paths ($/sql/...) are relative to
: "${SOURCE_DIR:=/src/TrinityCore}"
# REALM_SECURITY: auth.realmlist.allowedSecurityLevel, the lowest account security level that may enter the realm
# (0 player, 1 moderator, 2 game master, 3 administrator). bnetserver lists a realm only to accounts allowed in it, so a
# test realm with REALM_SECURITY=3 is seen by administrators alone. Unset: the row's value is left as it is.
: "${REALM_SECURITY:=}"
# REALM_GROUP: auth.realmlist.Battlegroup (1-255). The realms of one group are one sub-region in the game, the "super realm" whose
# ruleset screen offers one card per realm (a main group, a test group); the launcher lists groups. Unset: the first realm's.
: "${REALM_GROUP:=}"

# The values above go into configs and SQL unquoted: refuse anything but plain names and numbers.
check_realm_env() {
    local v
    [[ "$REALM_ID" =~ ^[1-9][0-9]{0,8}$ ]] \
        || { echo "[entrypoint] ERROR: REALM_ID must be a positive number, got '$REALM_ID'" >&2; exit 1; }
    [[ "$WORLD_PORT" =~ ^[1-9][0-9]{0,4}$ ]] && [ "$WORLD_PORT" -le 65535 ] \
        || { echo "[entrypoint] ERROR: WORLD_PORT must be a TCP port, got '$WORLD_PORT'" >&2; exit 1; }
    realm_type_settings >/dev/null
    [[ "$AUTH_UPDATES" =~ ^[01]$ ]] \
        || { echo "[entrypoint] ERROR: AUTH_UPDATES must be 0 or 1, got '$AUTH_UPDATES'" >&2; exit 1; }
    [[ "$WORLD_UPDATES" =~ ^[01]$ ]] \
        || { echo "[entrypoint] ERROR: WORLD_UPDATES must be 0 or 1, got '$WORLD_UPDATES'" >&2; exit 1; }
    [[ "$AUTH_DB_PORT" =~ ^[1-9][0-9]{0,4}$ ]] \
        || { echo "[entrypoint] ERROR: AUTH_DB_PORT must be a TCP port, got '$AUTH_DB_PORT'" >&2; exit 1; }
    [ -z "$REALM_SECURITY" ] || [[ "$REALM_SECURITY" =~ ^[0-3]$ ]] \
        || { echo "[entrypoint] ERROR: REALM_SECURITY must be 0-3, got '$REALM_SECURITY'" >&2; exit 1; }
    [ -z "$REALM_GROUP" ] || { [[ "$REALM_GROUP" =~ ^[1-9][0-9]{0,2}$ ]] && [ "$REALM_GROUP" -le 255 ]; } \
        || { echo "[entrypoint] ERROR: REALM_GROUP must be 1-255, got '$REALM_GROUP'" >&2; exit 1; }
    for v in AUTH_DB CHARACTERS_DB WORLD_DB HOTFIXES_DB PLAYERBOT_DB; do
        [[ "${!v}" =~ ^[A-Za-z0-9_]{1,64}$ ]] \
            || { echo "[entrypoint] ERROR: $v must be a database name of letters, digits and _, got '${!v}'" >&2; exit 1; }
    done
}

# realm_type_settings: "<GameType> <contentSetId> <SuperDistrictID>" for REALM_TYPE.
# GameType is TrinityCore's RealmType (src/server/shared/Realm/Realm.h): REALM_TYPE_NORMAL = 0, REALM_TYPE_PVP = 1,
# REALM_TYPE_RP = 6, REALM_TYPE_RPPVP = 8. worldserver writes it into auth.realmlist.icon itself at every start
# (World::SetInitialWorldSettings), and register_realm writes the same value before that.
# The Classic 1.60 client picks a realm by ruleset, not by icon: realmlist.contentSetId, the ruleset's season (136 PvP,
# 137 Normal, 138 Roleplay; GetClassicSuperDistrictForContentSet in src/server/shared/Realm/Realm.cpp maps it to the super
# district 1 PvP, 2 Normal, 3 Roleplay). Classic has no RP-PvP ruleset, so rppvp is listed under Roleplay.
realm_type_settings() {
    case "$REALM_TYPE" in
        pve)   echo "0 137 2" ;;
        pvp)   echo "1 136 1" ;;
        rp)    echo "6 138 3" ;;
        rppvp) echo "8 138 3" ;;
        *) echo "[entrypoint] ERROR: REALM_TYPE must be pve, pvp, rp or rppvp, got '$REALM_TYPE'" >&2; exit 1 ;;
    esac
}

# setkey <file> <key> <value>: replaces "key = ..." or appends it when the .dist has no such line
# (awk + ENVIRON, so passwords containing & \ | / are written verbatim)
setkey() {
    local file="$1" tmp
    tmp="$(mktemp)"
    K="$2" V="$3" awk '
        BEGIN { k = ENVIRON["K"]; v = ENVIRON["V"]; found = 0 }
        index($0, k) == 1 && substr($0, length(k) + 1) ~ /^[ \t]*=/ { print k " = " v; found = 1; next }
        { print }
        END { if (!found) { print ""; print k " = " v } }
    ' "$file" > "$tmp"
    cat "$tmp" > "$file"
    rm -f "$tmp"
}

# apply_overrides <conf> <name>: "Key = Value" lines from overrides/<name>.conf win over everything
apply_overrides() {
    local file="$1" src="$OVERRIDES/$2.conf" line key value
    [ -f "$src" ] || return 0
    while IFS= read -r line || [ -n "$line" ]; do
        line="${line%%$'\r'}"
        [[ "$line" =~ ^[[:space:]]*(#|$) ]] && continue
        key="$(echo "${line%%=*}" | xargs)"
        value="$(echo "${line#*=}" | sed -E 's/^[[:space:]]+//; s/[[:space:]]+$//')"
        setkey "$file" "$key" "$value"
    done < "$src"
    echo "[entrypoint] applied overrides from $src"
}

db_info() { echo "\"${DB_HOST};${DB_PORT};${DB_USER};${DB_PASSWORD};$1\""; }
auth_db_info() { echo "\"${AUTH_DB_HOST};${AUTH_DB_PORT};${AUTH_DB_USER};${AUTH_DB_PASSWORD};${AUTH_DB}\""; }

mysql_q() {
    MYSQL_PWD="$DB_PASSWORD" mysql --connect-timeout=5 -h"$DB_HOST" -P"$DB_PORT" -u"$DB_USER" -N -B -e "$1"
}

# auth_q: a query against the auth database's server (the central login's, when the realm uses one)
auth_q() {
    MYSQL_PWD="$AUTH_DB_PASSWORD" mysql --connect-timeout=5 -h"$AUTH_DB_HOST" -P"$AUTH_DB_PORT" -u"$AUTH_DB_USER" -N -B -e "$1"
}

wait_for_mysql() {
    # bash as PID 1 ignores SIGTERM unless it is trapped: without this a pod stopped while its database is unreachable
    # waits out its whole grace period. The server itself is exec'd and handles the signal on its own.
    trap 'echo "[entrypoint] stopped while waiting for the database"; exit 143' TERM INT
    echo "[entrypoint] waiting for MySQL at ${DB_HOST}:${DB_PORT}..."
    until mysql_q "SELECT 1" >/dev/null 2>&1; do sleep 2; done
    if [ "$AUTH_DB_HOST:$AUTH_DB_PORT" != "$DB_HOST:$DB_PORT" ]; then
        echo "[entrypoint] waiting for the auth database at ${AUTH_DB_HOST}:${AUTH_DB_PORT}..."
        until auth_q "SELECT 1" >/dev/null 2>&1; do sleep 2; done
    fi
}

# update_files <db>: the names of the update files this image ships for <db>, in the directories its updates_include
# table names (the updater reads the same directories and records each file it applies by name in <db>.updates)
update_files() {
    local path
    mysql_q "SELECT path FROM \`$1\`.updates_include" | while IFS= read -r path; do
        path="${SOURCE_DIR}${path#\$}"
        if [ -d "$path" ]; then find "$path" -type f -name '*.sql' | sed 's#.*/##'; fi
    done | sort -u
}

# missing_updates <db>: how many of this image's update files <db>.updates does not record yet. Before the database
# has its updater tables (its owner has not created it yet) the answer is empty, which the caller treats as not ready.
missing_updates() {
    local want have
    want="$(update_files "$1" 2>/dev/null)" || return 0
    [ -n "$want" ] || return 0
    have="$(mysql_q "SELECT name FROM \`$1\`.updates" 2>/dev/null)" || return 0
    comm -23 <(echo "$want") <(echo "$have" | sort -u) | grep -c . || true
}

# wait_world_updates: with WORLD_UPDATES=0, wait until the realm that owns the shared world and hotfixes databases has
# applied every update this image ships to them. Runs after wait_for_mysql, whose TERM trap also ends this wait.
wait_world_updates() {
    local db n told
    [ "$WORLD_UPDATES" = 0 ] || return 0
    for db in "$WORLD_DB" "$HOTFIXES_DB"; do
        told=-60
        while n="$(missing_updates "$db")"; [ "$n" != 0 ]; do
            if (( SECONDS - told >= 60 )); then
                echo "[entrypoint] WORLD_UPDATES=0: waiting for the realm that applies the ${db} updates" \
                    "(${n:-all} of this image's update files not applied yet)"
                told=$SECONDS
            fi
            sleep 5
        done
        echo "[entrypoint] ${db}: every update of this image is applied"
    done
}

# DBC.Locale: DBC_LOCALE if set, else the first language folder found in data/dbc (the client's language)
dbc_locale() {
    local name="${DBC_LOCALE:-}" i
    local -a names=(enUS koKR frFR deDE zhCN zhTW esES esMX ruRU none ptBR itIT)
    if [ -z "$name" ]; then
        if [ -d "$ROOT/data/dbc/enUS" ]; then
            name=enUS
        else
            name="$(ls "$ROOT/data/dbc" 2>/dev/null | head -n1)"
        fi
    fi
    for i in "${!names[@]}"; do
        [ "${names[$i]}" = "$name" ] && { echo "$i"; return; }
    done
    echo 0
}

configure_worldserver() {
    local f="$ETC/worldserver.conf" game_type content_set super_district
    read -r game_type content_set super_district < <(realm_type_settings)
    cp "$ETC/worldserver.conf.dist" "$f"
    # Databases with other names work with the updater too: Updates.AutoSetup creates a missing one (CREATE DATABASE with
    # the user's grant on that name) and DBUpdater rewrites the world.table prefixes in sql/custom to the configured name.
    setkey "$f" LoginDatabaseInfo     "$(auth_db_info)"
    setkey "$f" WorldDatabaseInfo     "$(db_info "$WORLD_DB")"
    setkey "$f" CharacterDatabaseInfo "$(db_info "$CHARACTERS_DB")"
    setkey "$f" HotfixDatabaseInfo    "$(db_info "$HOTFIXES_DB")"
    setkey "$f" RealmID "$REALM_ID"
    setkey "$f" WorldServerPort "$WORLD_PORT"
    setkey "$f" GameType "$game_type"
    setkey "$f" Expansion 0
    setkey "$f" BindIP '"0.0.0.0"'
    setkey "$f" DataDir "\"$ROOT/data\""
    setkey "$f" LogsDir "\"$ROOT/logs\""
    setkey "$f" SourceDirectory '"/src/TrinityCore"'
    setkey "$f" MySQLExecutable '"/usr/bin/mysql"'
    setkey "$f" Network.SkipBuildAuthKeyCheck 1
    setkey "$f" Network.EnterEncryptedModeRegionGroup 8
    setkey "$f" Realm.CfgContentSetID "$content_set"
    setkey "$f" Realm.SuperDistrictID "$super_district"
    # 1 auth, 2 characters (always: each realm has its own), 4 world and 8 hotfixes (shared within a realm group)
    setkey "$f" Updates.EnableDatabases "$((AUTH_UPDATES + 2 + (WORLD_UPDATES ? 12 : 0)))"
    setkey "$f" Updates.AutoSetup 1
    setkey "$f" DBC.Locale "$(dbc_locale)"
    setkey "$f" mmap.enablePathFinding "${MMAP_PATHFINDING:-0}"
    # PACKET_LOG=1: every world packet in logs/World.pkt (diagnostics only, grows quickly; read with scripts/pkt-dump.py)
    if [ "${PACKET_LOG:-0}" = 1 ]; then
        setkey "$f" PacketLogFile '"World.pkt"'
    fi
    # ~1 million harmless DB warnings per start: file only, not console
    setkey "$f" Logger.sql.sql 5,DBErrors
    setkey "$f" Ra.Enable 0
    # SOAP: used by the account website, reachable only on the internal Docker network (port never published)
    if [ "${SOAP_ENABLED:-0}" = 1 ]; then
        setkey "$f" SOAP.Enabled 1
        setkey "$f" SOAP.IP '"0.0.0.0"'
        setkey "$f" SOAP.Port 7878
    else
        setkey "$f" SOAP.Enabled 0
    fi
    # same gameplay settings as the repack
    setkey "$f" Classic.GuildFinder 1
    setkey "$f" Classic.Shop.Enabled 1
    setkey "$f" AccountInstancesPerHour 5
    setkey "$f" PlayerSave.Stats.MinLevel 1
    set_accepted_builds "$f"
    apply_overrides "$f" worldserver
    configure_bots
}

# worldserver.conf.d/*.conf is read after worldserver.conf, in name order, so the bots' zz-forever-bots.conf would win
# over worldserver.conf. Two files sort after it: zzz-docker.conf (the bot bridge, from the environment) and
# zzzz-overrides.conf (a copy of overrides/worldserver.conf), so the overrides still win over everything.
configure_bots() {
    local d="$ETC/worldserver.conf.d"
    mkdir -p "$d" "${BOT_BRIDGE_DIR:-$ROOT/bridge}"
    {
        echo "[worldserver]"
        echo "# Generated by the Docker entrypoint on every start"
        # after zz-forever-bots.conf, which names the default "playerbot"
        echo "Playerbot.SharedDatabase = \"${PLAYERBOT_DB}\""
        if [ "${BOT_BRIDGE:-0}" = 1 ]; then
            # bots talk and act through the bot-bridge container (shared folder BOT_BRIDGE_DIR), which asks a model
            echo "Playerbot.Bridge.Enable = 1"
            echo "Playerbot.Bridge.Folder = \"${BOT_BRIDGE_DIR:-$ROOT/bridge}\""
            echo "Playerbot.Bridge.Swearing = ${BOT_SWEARING:-0}"
        else
            echo "Playerbot.Bridge.Enable = 0"
        fi
    } > "$d/zzz-docker.conf"
    if [ -f "$OVERRIDES/worldserver.conf" ]; then
        { echo "[worldserver]"; cat "$OVERRIDES/worldserver.conf"; } > "$d/zzzz-overrides.conf"
    else
        rm -f "$d/zzzz-overrides.conf"
    fi
}

# The bots' shared database (names, roads, dungeon scripts) is not created by the updater: import it once, when the
# PLAYERBOT_DB database is still empty. The database itself and the grant come from mysql-init (see k8s/README.md for an
# existing MySQL volume). The schema file creates and uses `playerbot` by name; another name is substituted on the way in.
init_playerbot_db() {
    local dir=/src/TrinityCore/sql/playerbot_shared n
    [ -f "$dir/playerbot_shared_schema.sql" ] || return 0
    # SHOW DATABASES lists only the databases this user has rights on (information_schema would answer 0 either way)
    if [ "$(mysql_q "SHOW DATABASES LIKE '${PLAYERBOT_DB//_/\\_}'")" != "$PLAYERBOT_DB" ]; then
        echo "[entrypoint] WARNING: the ${PLAYERBOT_DB} database is not reachable as ${DB_USER}; the bots run without it." >&2
        echo "[entrypoint] Create it once as root: CREATE DATABASE \`${PLAYERBOT_DB}\`; GRANT ALL ON \`${PLAYERBOT_DB}\`.* TO '${DB_USER}'@'%';" >&2
        return 0
    fi
    n="$(mysql_q "SELECT COUNT(*) FROM information_schema.tables WHERE table_schema='${PLAYERBOT_DB}'")"
    [ "$n" = 0 ] || return 0
    echo "[entrypoint] importing the bots' shared database (${PLAYERBOT_DB})..."
    playerbot_schema_sql "$dir/playerbot_shared_schema.sql" \
        | MYSQL_PWD="$DB_PASSWORD" mysql -h"$DB_HOST" -P"$DB_PORT" -u"$DB_USER"
    MYSQL_PWD="$DB_PASSWORD" mysql -h"$DB_HOST" -P"$DB_PORT" -u"$DB_USER" "$PLAYERBOT_DB" < "$dir/playerbot_shared_data.sql"
    echo "[entrypoint] ${PLAYERBOT_DB}: $(mysql_q "SELECT COUNT(*) FROM information_schema.tables WHERE table_schema='${PLAYERBOT_DB}'") tables"
}

# playerbot_schema_sql <file>: the schema dump with its CREATE DATABASE and USE statements naming PLAYERBOT_DB
playerbot_schema_sql() {
    sed -E "/^(CREATE DATABASE|USE) /s/\`playerbot\`/\`${PLAYERBOT_DB}\`/" "$1"
}

configure_bnetserver() {
    local f="$ETC/bnetserver.conf"
    cp "$ETC/bnetserver.conf.dist" "$f"
    setkey "$f" LoginDatabaseInfo "$(auth_db_info)"
    setkey "$f" BindIP '"0.0.0.0"'
    setkey "$f" LoginREST.ExternalAddress "$LOGIN_HOSTNAME"
    setkey "$f" LoginREST.LocalAddress "$LOGIN_HOSTNAME"
    setkey "$f" CertificatesFile "\"$CERTS/forever.cert.pem\""
    setkey "$f" PrivateKeyFile "\"$CERTS/forever.key.pem\""
    setkey "$f" LogsDir "\"$ROOT/logs\""
    setkey "$f" Realm.CfgContentSetID 137
    setkey "$f" Realm.SuperDistrictID 2
    set_accepted_builds "$f"
    apply_overrides "$f" bnetserver
}

check_data() {
    local missing=0 d
    for d in dbc maps vmaps; do
        [ -d "$ROOT/data/$d" ] || { echo "[entrypoint] ERROR: $ROOT/data/$d is missing"; missing=1; }
    done
    [ -f "$ROOT/data/vmaps/GameObjectModels.dtree" ] || { echo "[entrypoint] ERROR: vmaps/GameObjectModels.dtree is missing"; missing=1; }
    if [ "$missing" = 1 ]; then
        echo "[entrypoint] Extract dbc, gt, maps, vmaps (cameras) from the client and put them in ./data (see README)."
        exit 1
    fi
}

# World bots are only placed where the navigation mesh (data/mmaps) exists, and the bots' own log is the only place that
# says so. Say it where people look, with the fix.
check_mmaps() {
    ls "$ROOT/data/mmaps/"*.mmap >/dev/null 2>&1 && return 0
    if [ -f "$ETC/worldserver.conf.d/zz-forever-bots.conf" ]; then
        echo "[entrypoint] WARNING: no navigation mesh in data/mmaps: world bots will not be placed around players."
        echo "[entrypoint]          Generate it once: docker compose run --rm -e MMAPS_ONLY=1 extractor, then restart worldserver."
    elif [ "${MMAP_PATHFINDING:-0}" = 1 ]; then
        echo "[entrypoint] WARNING: MMAP_PATHFINDING=1 but data/mmaps is empty: creatures move without pathfinding."
    fi
}

check_certs() {
    if [ ! -f "$CERTS/forever.cert.pem" ] || [ ! -f "$CERTS/forever.key.pem" ]; then
        echo "[entrypoint] ERROR: $CERTS/forever.cert.pem and forever.key.pem are required."
        echo "[entrypoint] Generate them with ./scripts/gen-certs.sh (see README)."
        exit 1
    fi
}

# CLIENT_BUILD (e.g. 71346, or a comma-separated list "71346,71309"): client builds newer than the branch knows.
# The forever branch keeps realm 70 on its protocol build (realmlist.gamebuild) and lets newer clients in through
# Realm.AlsoAcceptBuilds plus one auth.build_info row per build (doc/NewClientBuild.md upstream). This does the same:
# the list goes into both configs, and the rows go into the last sql/custom/auth file, so worldserver's updater
# applies them (and re-applies them when the value changes) before the realm list and build list are loaded.
OVERRIDE_SQL=/src/TrinityCore/sql/custom/auth/2099_12_31_99_auth_client_build_override.sql
client_builds() {
    [ -n "${CLIENT_BUILD:-}" ] || return 0
    if ! [[ "$CLIENT_BUILD" =~ ^[0-9]+(,[0-9]+)*$ ]]; then
        echo "[entrypoint] ERROR: CLIENT_BUILD must be a build number or a comma-separated list (e.g. 71346), got '$CLIENT_BUILD'" >&2
        exit 1
    fi
    echo "$CLIENT_BUILD"
}

set_accepted_builds() {
    local builds
    builds="$(client_builds)"
    setkey "$1" Realm.AlsoAcceptBuilds "\"${builds}\""
}

write_client_build_override() {
    local builds b
    builds="$(client_builds)"
    if [ -z "$builds" ]; then
        rm -f "$OVERRIDE_SQL"
        return 0
    fi
    {
        echo "-- Generated by the Docker entrypoint from CLIENT_BUILD=${builds} (not from the forever branch)"
        for b in ${builds//,/ }; do
            echo "DELETE FROM \`build_info\` WHERE \`build\`=${b};"
            echo "INSERT INTO \`build_info\` (\`build\`,\`majorVersion\`,\`minorVersion\`,\`bugfixVersion\`,\`hotfixVersion\`) VALUES (${b},1,60,1,NULL);"
        done
    } > "$OVERRIDE_SQL"
    echo "[entrypoint] CLIENT_BUILD=${builds}: accepted besides the realm's own build"
}

# The realm row is created by the auth updates that worldserver applies on its first start.
update_realmlist() {
    echo "[entrypoint] waiting for realm ${REALM_ID} in ${AUTH_DB}.realmlist (worldserver creates it on first start)..."
    until [ "$(auth_q "SELECT COUNT(*) FROM \`${AUTH_DB}\`.realmlist WHERE id=${REALM_ID}" 2>/dev/null || echo 0)" = "1" ]; do
        sleep 5
    done
    auth_q "UPDATE \`${AUTH_DB}\`.realmlist SET name='${REALM_NAME//\'/\'\'}', address='${PUBLIC_ADDRESS}', \
        localAddress='${REALM_LOCAL_ADDRESS}', localSubnetMask='${REALM_LOCAL_SUBNET_MASK}', flag=0 WHERE id=${REALM_ID}"
    echo "[entrypoint] realm ${REALM_ID}: address=${PUBLIC_ADDRESS} localAddress=${REALM_LOCAL_ADDRESS}"
}

# register_realm (worldserver, before it starts): the realm's own row in auth.realmlist. bnetserver serves every realm of
# the auth database but knows only one REALM_ID, so each worldserver looks after its realm: the row is added when it is
# missing (worldserver stops at start without it), and its port, type (icon) and ruleset (contentSetId) follow the
# environment. With the defaults that is port 8085, icon 0 and content set 137: what realm 70 already has.
# On an auth database that is still empty the updater has not created realmlist yet: nothing to do, the auth updates add
# realm 70 (another REALM_ID gets its row on the next start).
register_realm() {
    local game_type content_set super_district realms name
    read -r game_type content_set super_district < <(realm_type_settings)
    realms="\`${AUTH_DB}\`.realmlist"
    if [ "$(auth_q "SELECT COUNT(*) FROM information_schema.columns WHERE table_schema='${AUTH_DB}' AND table_name='realmlist' AND column_name='contentSetId'")" != 1 ]; then
        echo "[entrypoint] ${AUTH_DB}.realmlist is not set up yet (first start): the auth updates create it"
        return 0
    fi
    name="${REALM_NAME//\'/\'\'}"
    if [ "$(auth_q "SELECT COUNT(*) FROM ${realms} WHERE id=${REALM_ID}")" = 0 ]; then
        # gamebuild, Region and Battlegroup (the client's 70-1-<id> realm address) as on the first realm; offline (flag 2)
        # until this worldserver has started
        echo "[entrypoint] adding realm ${REALM_ID} (${REALM_NAME}) to ${AUTH_DB}.realmlist"
        auth_q "INSERT INTO ${realms} (id, name, address, localAddress, localSubnetMask, port, icon, flag, timezone, gamebuild, Region, Battlegroup, contentSetId)
            SELECT ${REALM_ID}, '${name}', '${PUBLIC_ADDRESS}', '${REALM_LOCAL_ADDRESS}', '${REALM_LOCAL_SUBNET_MASK}', ${WORLD_PORT}, ${game_type}, 2,
                   COALESCE(MIN(r.timezone), 1), COALESCE(MIN(r.gamebuild), 0), COALESCE(MIN(r.Region), 1), ${REALM_GROUP:-COALESCE(MIN(r.Battlegroup), 1)}, ${content_set}
            FROM (SELECT timezone, gamebuild, Region, Battlegroup FROM ${realms} ORDER BY id LIMIT 1) r" \
            || { echo "[entrypoint] ERROR: could not add realm ${REALM_ID}: REALM_NAME must differ from every other realm's name" >&2; exit 1; }
    fi
    auth_q "UPDATE ${realms} SET port=${WORLD_PORT}, icon=${game_type}, contentSetId=${content_set} WHERE id=${REALM_ID}"
    if [ -n "$REALM_GROUP" ]; then
        auth_q "UPDATE ${realms} SET Battlegroup=${REALM_GROUP} WHERE id=${REALM_ID}"
        echo "[entrypoint] realm ${REALM_ID}: in realm group ${REALM_GROUP}"
    fi
    if [ -n "$REALM_SECURITY" ]; then
        auth_q "UPDATE ${realms} SET allowedSecurityLevel=${REALM_SECURITY} WHERE id=${REALM_ID}"
        echo "[entrypoint] realm ${REALM_ID}: open to accounts of security level ${REALM_SECURITY} and above"
    fi
    if [ -n "$REALM_PUBLIC" ]; then
        auth_q "UPDATE ${realms} SET name='${name}', address='${PUBLIC_ADDRESS}', localAddress='${REALM_LOCAL_ADDRESS}',
            localSubnetMask='${REALM_LOCAL_SUBNET_MASK}' WHERE id=${REALM_ID}" \
            || { echo "[entrypoint] ERROR: could not rename realm ${REALM_ID}: REALM_NAME must differ from every other realm's name" >&2; exit 1; }
    fi
    echo "[entrypoint] realm ${REALM_ID}: ${REALM_TYPE} (GameType ${game_type}, content set ${content_set}), port ${WORLD_PORT}"
}

# Sourced (docker/tests/entrypoint_test.sh): the functions only
[ "${BASH_SOURCE[0]}" = "$0" ] || return 0

case "${1:-worldserver}" in
    worldserver)
        shift || true
        check_realm_env
        configure_worldserver
        write_client_build_override
        check_data
        check_mmaps
        wait_for_mysql
        wait_world_updates
        init_playerbot_db
        register_realm
        exec "$ROOT/bin/worldserver" -c "$ETC/worldserver.conf" "$@"
        ;;
    bnetserver)
        shift || true
        check_realm_env
        configure_bnetserver
        check_certs
        wait_for_mysql
        update_realmlist
        exec "$ROOT/bin/bnetserver" -c "$ETC/bnetserver.conf" "$@"
        ;;
    *)
        exec "$@"
        ;;
esac
