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
: "${PUBLIC_ADDRESS:=127.0.0.1}"
: "${REALM_LOCAL_ADDRESS:=127.0.0.1}"
: "${REALM_LOCAL_SUBNET_MASK:=255.255.255.0}"
: "${REALM_NAME:=Forever}"
: "${REALM_ID:=70}"
: "${LOGIN_HOSTNAME:=trinity.actual.battle.net}"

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

mysql_q() {
    MYSQL_PWD="$DB_PASSWORD" mysql -h"$DB_HOST" -P"$DB_PORT" -u"$DB_USER" -N -B -e "$1"
}

wait_for_mysql() {
    echo "[entrypoint] waiting for MySQL at ${DB_HOST}:${DB_PORT}..."
    until mysql_q "SELECT 1" >/dev/null 2>&1; do sleep 2; done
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
    local f="$ETC/worldserver.conf"
    cp "$ETC/worldserver.conf.dist" "$f"
    setkey "$f" LoginDatabaseInfo     "$(db_info auth)"
    setkey "$f" WorldDatabaseInfo     "$(db_info world)"
    setkey "$f" CharacterDatabaseInfo "$(db_info characters)"
    setkey "$f" HotfixDatabaseInfo    "$(db_info hotfixes)"
    setkey "$f" RealmID 70
    setkey "$f" Expansion 0
    setkey "$f" BindIP '"0.0.0.0"'
    setkey "$f" DataDir "\"$ROOT/data\""
    setkey "$f" LogsDir "\"$ROOT/logs\""
    setkey "$f" SourceDirectory '"/src/TrinityCore"'
    setkey "$f" MySQLExecutable '"/usr/bin/mysql"'
    setkey "$f" Network.SkipBuildAuthKeyCheck 1
    setkey "$f" Network.EnterEncryptedModeRegionGroup 8
    setkey "$f" Realm.CfgContentSetID 137
    setkey "$f" Realm.SuperDistrictID 2
    setkey "$f" Updates.EnableDatabases 15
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
# over worldserver.conf. Three files sort after it: zzz-docker.conf (the bot bridge, from the environment),
# zzz-profile.conf (the deployment's committed profile, SERVER_PROFILE) and zzzz-overrides.conf (a copy of
# overrides/worldserver.conf), so the overrides still win over everything.
configure_bots() {
    local d="$ETC/worldserver.conf.d"
    mkdir -p "$d" "${BOT_BRIDGE_DIR:-$ROOT/bridge}"
    {
        echo "[worldserver]"
        echo "# Generated by the Docker entrypoint on every start"
        if [ "${BOT_BRIDGE:-0}" = 1 ]; then
            # bots talk and act through the bot-bridge container (shared folder BOT_BRIDGE_DIR), which asks a model
            echo "Playerbot.Bridge.Enable = 1"
            echo "Playerbot.Bridge.Folder = \"${BOT_BRIDGE_DIR:-$ROOT/bridge}\""
            echo "Playerbot.Bridge.Swearing = ${BOT_SWEARING:-0}"
        else
            echo "Playerbot.Bridge.Enable = 0"
        fi
    } > "$d/zzz-docker.conf"
    # The deployment's committed server profile (docker/profiles/<name>.conf): after the bots' defaults and the bridge
    # lines, before the overrides, so a release ships these values and an override still wins.
    if [ -n "${SERVER_PROFILE:-}" ]; then
        if [ -f "$ETC/profiles/$SERVER_PROFILE.conf" ]; then
            { echo "[worldserver]"; cat "$ETC/profiles/$SERVER_PROFILE.conf"; } > "$d/zzz-profile.conf"
        else
            echo "[entrypoint] SERVER_PROFILE=$SERVER_PROFILE but no $ETC/profiles/$SERVER_PROFILE.conf: no profile applied" >&2
            rm -f "$d/zzz-profile.conf"
        fi
    else
        rm -f "$d/zzz-profile.conf"
    fi
    if [ -f "$OVERRIDES/worldserver.conf" ]; then
        { echo "[worldserver]"; cat "$OVERRIDES/worldserver.conf"; } > "$d/zzzz-overrides.conf"
    else
        rm -f "$d/zzzz-overrides.conf"
    fi
}

# The bots' shared database (names, roads, dungeon scripts) is not created by the updater: import it once, when the
# playerbot database is still empty. The database itself and the grant come from mysql-init (see k8s/README.md for an
# existing MySQL volume).
init_playerbot_db() {
    local dir=/src/TrinityCore/sql/playerbot_shared n
    [ -f "$dir/playerbot_shared_schema.sql" ] || return 0
    # SHOW DATABASES lists only the databases this user has rights on (information_schema would answer 0 either way)
    if [ "$(mysql_q "SHOW DATABASES LIKE 'playerbot'")" != playerbot ]; then
        echo "[entrypoint] WARNING: the playerbot database is not reachable as ${DB_USER}; the bots run without it." >&2
        echo "[entrypoint] Create it once as root: CREATE DATABASE playerbot; GRANT ALL ON playerbot.* TO '${DB_USER}'@'%';" >&2
        return 0
    fi
    n="$(mysql_q "SELECT COUNT(*) FROM information_schema.tables WHERE table_schema='playerbot'")"
    [ "$n" = 0 ] || return 0
    echo "[entrypoint] importing the bots' shared database (playerbot)..."
    MYSQL_PWD="$DB_PASSWORD" mysql -h"$DB_HOST" -P"$DB_PORT" -u"$DB_USER" < "$dir/playerbot_shared_schema.sql"
    MYSQL_PWD="$DB_PASSWORD" mysql -h"$DB_HOST" -P"$DB_PORT" -u"$DB_USER" playerbot < "$dir/playerbot_shared_data.sql"
    echo "[entrypoint] playerbot: $(mysql_q "SELECT COUNT(*) FROM information_schema.tables WHERE table_schema='playerbot'") tables"
}

configure_bnetserver() {
    local f="$ETC/bnetserver.conf"
    cp "$ETC/bnetserver.conf.dist" "$f"
    setkey "$f" LoginDatabaseInfo "$(db_info auth)"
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
    echo "[entrypoint] waiting for realm ${REALM_ID} in auth.realmlist (worldserver creates it on first start)..."
    until [ "$(mysql_q "SELECT COUNT(*) FROM auth.realmlist WHERE id=${REALM_ID}" 2>/dev/null || echo 0)" = "1" ]; do
        sleep 5
    done
    mysql_q "UPDATE auth.realmlist SET name='${REALM_NAME//\'/\'\'}', address='${PUBLIC_ADDRESS}', \
        localAddress='${REALM_LOCAL_ADDRESS}', localSubnetMask='${REALM_LOCAL_SUBNET_MASK}', flag=0 WHERE id=${REALM_ID}"
    echo "[entrypoint] realm ${REALM_ID}: address=${PUBLIC_ADDRESS} localAddress=${REALM_LOCAL_ADDRESS}"
}

case "${1:-worldserver}" in
    worldserver)
        shift || true
        configure_worldserver
        write_client_build_override
        check_data
        check_mmaps
        wait_for_mysql
        init_playerbot_db
        exec "$ROOT/bin/worldserver" -c "$ETC/worldserver.conf" "$@"
        ;;
    bnetserver)
        shift || true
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
