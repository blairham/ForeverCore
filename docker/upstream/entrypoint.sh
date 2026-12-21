#!/bin/sh
# The entrypoint of an upstream TrinityCore flavor's image (docker/upstream/Dockerfile): writes the server's .conf
# from its .conf.dist and the environment on every start, then runs it. POSIX sh: the image is upstream's server and
# nothing else of ForeverCore (whose docker/entrypoint.sh is for ForeverCore alone).
#
# Usage: entrypoint.sh worldserver | bnetserver | authserver | extract | configure <server> | <any command>
#   configure <server>  writes that server's .conf and prints it with the passwords masked, then stops (for a test)
#
# Everything that tells one realm, flavor or deployment from another comes from the environment:
#   DB_HOST, DB_PORT, DB_USER, DB_PASSWORD     the realm's MySQL (DB_PASSWORD required)
#   AUTH_DB                                    the flavor's auth database (default auth)
#   CHARACTERS_DB, WORLD_DB, HOTFIXES_DB       the realm's (defaults characters, world, hotfixes; HOTFIXES_DB only
#                                              where the branch has a hotfixes database: not 3.3.5)
#   AUTH_DB_HOST/PORT/USER/PASSWORD            the auth database's server, when it is another (default: the DB_ ones)
#   REALM_ID, REALM_NAME, REALM_TYPE           auth.realmlist id, name and pve | pvp | rp | rppvp (defaults 1, Trinity,
#                                              pve)
#   WORLD_PORT                                 worldserver's port and the realm row's (default 8085)
#   PUBLIC_ADDRESS, REALM_LOCAL_ADDRESS,       the realm row's addresses (what the client connects to)
#   REALM_LOCAL_SUBNET_MASK
#   LOGIN_PORT                                 bnetserver's BattlenetPort (default 1119), authserver's RealmServerPort
#                                              (default 3724)
#   LOGIN_REST_PORT                            bnetserver's LoginREST.Port (default 8081)
#   LOGIN_HOSTNAME                             bnetserver's LoginREST address (default PUBLIC_ADDRESS)
#   AUTH_UPDATES, WORLD_UPDATES                1/0: whether worldserver applies the auth and the world/hotfixes updates
#                                              (default 1 each; a realm sharing them with another leaves them to it)
#   SOAP_ENABLED, MMAP_PATHFINDING, DBC_LOCALE, PACKET_LOG
# "Key = Value" lines in /opt/trinitycore/overrides/<server>.conf win over all of it.
set -eu

ROOT=/opt/trinitycore
ETC="$ROOT/etc"
BIN="$ROOT/bin"
CERTS="$ROOT/certs"
OVERRIDES="$ROOT/overrides"
SOURCE_DIR=/src/TrinityCore

: "${DB_HOST:=mysql}"
: "${DB_PORT:=3306}"
: "${DB_USER:=trinity}"
: "${REALM_ID:=1}"
: "${REALM_NAME:=Trinity}"
: "${REALM_TYPE:=pve}"
: "${WORLD_PORT:=8085}"
: "${PUBLIC_ADDRESS:=127.0.0.1}"
: "${REALM_LOCAL_ADDRESS:=127.0.0.1}"
: "${REALM_LOCAL_SUBNET_MASK:=255.255.255.0}"
: "${AUTH_DB:=auth}"
: "${CHARACTERS_DB:=characters}"
: "${WORLD_DB:=world}"
: "${HOTFIXES_DB:=hotfixes}"
: "${AUTH_UPDATES:=1}"
: "${WORLD_UPDATES:=1}"

say() { echo "[entrypoint] $*"; }
die() {
    echo "[entrypoint] ERROR: $*" >&2
    exit 1
}

# matches <value> <extended regex>: the whole value matches
matches() { printf '%s\n' "$1" | grep -Eqx "$2"; }

# The values below go into configs and SQL unquoted: plain names and numbers only.
# shellcheck disable=SC2154 # x is set by each eval
check_env() {
    [ -n "${DB_PASSWORD:-}" ] || die "DB_PASSWORD must be set"
    : "${AUTH_DB_HOST:=$DB_HOST}" "${AUTH_DB_PORT:=$DB_PORT}" "${AUTH_DB_USER:=$DB_USER}"
    : "${AUTH_DB_PASSWORD:=$DB_PASSWORD}"
    matches "$REALM_ID" '[1-9][0-9]{0,8}' || die "REALM_ID must be a positive number, got '$REALM_ID'"
    for v in WORLD_PORT DB_PORT AUTH_DB_PORT; do
        eval "x=\$$v"
        { matches "$x" '[1-9][0-9]{0,4}' && [ "$x" -le 65535 ]; } || die "$v must be a TCP port, got '$x'"
    done
    for v in AUTH_DB CHARACTERS_DB WORLD_DB HOTFIXES_DB; do
        eval "x=\$$v"
        matches "$x" '[A-Za-z0-9_]{1,64}' || die "$v must be a database name of letters, digits and _, got '$x'"
    done
    for v in AUTH_UPDATES WORLD_UPDATES; do
        eval "x=\$$v"
        matches "$x" '[01]' || die "$v must be 0 or 1, got '$x'"
    done
    matches "$REALM_NAME" "[A-Za-z0-9][A-Za-z0-9 '-]{0,31}" \
        || die "REALM_NAME must be up to 32 letters, digits, spaces, - and ', got '$REALM_NAME'"
    for v in PUBLIC_ADDRESS REALM_LOCAL_ADDRESS REALM_LOCAL_SUBNET_MASK; do
        eval "x=\$$v"
        matches "$x" '[A-Za-z0-9.:-]{1,255}' || die "$v must be an address or host name, got '$x'"
    done
    game_type >/dev/null
}

# game_type: TrinityCore's RealmType for REALM_TYPE (auth.realmlist.icon, worldserver.conf GameType), the same on every
# branch: 0 normal, 1 PvP, 6 RP, 8 RP-PvP
game_type() {
    case "$REALM_TYPE" in
        pve) echo 0 ;;
        pvp) echo 1 ;;
        rp) echo 6 ;;
        rppvp) echo 8 ;;
        *) die "REALM_TYPE must be pve, pvp, rp or rppvp, got '$REALM_TYPE'" ;;
    esac
}

# setkey <file> <key> <value>: replaces "key = ..." or appends it when the .dist has no such line (awk + ENVIRON, so
# a password with & \ | / is written as it is)
setkey() {
    tmp="$(mktemp)"
    K="$2" V="$3" awk '
        BEGIN { k = ENVIRON["K"]; v = ENVIRON["V"]; found = 0 }
        index($0, k) == 1 && substr($0, length(k) + 1) ~ /^[ \t]*=/ { print k " = " v; found = 1; next }
        { print }
        END { if (!found) { print ""; print k " = " v } }
    ' "$1" > "$tmp"
    cat "$tmp" > "$1"
    rm -f "$tmp"
}

# apply_overrides <conf> <name>: "Key = Value" lines from overrides/<name>.conf win over everything
apply_overrides() {
    src="$OVERRIDES/$2.conf"
    [ -f "$src" ] || return 0
    while IFS= read -r line || [ -n "$line" ]; do
        line="$(printf '%s' "$line" | tr -d '\r')"
        if printf '%s\n' "$line" | grep -Eq '^[[:space:]]*(#|$)'; then continue; fi
        key="$(printf '%s' "${line%%=*}" | sed -E 's/^[[:space:]]+//; s/[[:space:]]+$//')"
        value="$(printf '%s' "${line#*=}" | sed -E 's/^[[:space:]]+//; s/[[:space:]]+$//')"
        setkey "$1" "$key" "$value"
    done < "$src"
    say "applied overrides from $src"
}

db_info() { echo "\"${DB_HOST};${DB_PORT};${DB_USER};${DB_PASSWORD};$1\""; }
auth_db_info() { echo "\"${AUTH_DB_HOST};${AUTH_DB_PORT};${AUTH_DB_USER};${AUTH_DB_PASSWORD};${AUTH_DB}\""; }

auth_q() {
    MYSQL_PWD="$AUTH_DB_PASSWORD" mysql --connect-timeout=5 -h"$AUTH_DB_HOST" -P"$AUTH_DB_PORT" -u"$AUTH_DB_USER" -N -B -e "$1"
}

db_q() {
    MYSQL_PWD="$DB_PASSWORD" mysql --connect-timeout=5 -h"$DB_HOST" -P"$DB_PORT" -u"$DB_USER" -N -B -e "$1"
}

wait_for_mysql() {
    trap 'say "stopped while waiting for the database"; exit 143' TERM INT
    say "waiting for MySQL at ${DB_HOST}:${DB_PORT}..."
    until db_q "SELECT 1" >/dev/null 2>&1; do sleep 2; done
    if [ "$AUTH_DB_HOST:$AUTH_DB_PORT" != "$DB_HOST:$DB_PORT" ]; then
        say "waiting for the auth database at ${AUTH_DB_HOST}:${AUTH_DB_PORT}..."
        until auth_q "SELECT 1" >/dev/null 2>&1; do sleep 2; done
    fi
    trap - TERM INT
}

# has_hotfixes: this branch has a hotfixes database (master and the Classic branches; not 3.3.5)
has_hotfixes() { grep -q '^HotfixDatabaseInfo' "$ETC/worldserver.conf.dist"; }

common_keys() {
    setkey "$1" LogsDir "\"$ROOT/logs\""
    setkey "$1" SourceDirectory "\"$SOURCE_DIR\""
    setkey "$1" MySQLExecutable '"/usr/bin/mysql"'
    setkey "$1" BindIP '"0.0.0.0"'
}

configure_worldserver() {
    f="$ETC/worldserver.conf"
    cp "$ETC/worldserver.conf.dist" "$f"
    common_keys "$f"
    setkey "$f" LoginDatabaseInfo "$(auth_db_info)"
    setkey "$f" WorldDatabaseInfo "$(db_info "$WORLD_DB")"
    setkey "$f" CharacterDatabaseInfo "$(db_info "$CHARACTERS_DB")"
    # 1 auth, 2 characters (always: each realm has its own), 4 world and 8 hotfixes
    updates=$((AUTH_UPDATES + 2 + WORLD_UPDATES * 4))
    if has_hotfixes; then
        setkey "$f" HotfixDatabaseInfo "$(db_info "$HOTFIXES_DB")"
        updates=$((updates + WORLD_UPDATES * 8))
    fi
    setkey "$f" Updates.EnableDatabases "$updates"
    setkey "$f" Updates.AutoSetup 1
    setkey "$f" RealmID "$REALM_ID"
    setkey "$f" WorldServerPort "$WORLD_PORT"
    setkey "$f" GameType "$(game_type)"
    setkey "$f" DataDir "\"$ROOT/data\""
    setkey "$f" mmap.enablePathFinding "${MMAP_PATHFINDING:-0}"
    if [ -n "${DBC_LOCALE:-}" ]; then setkey "$f" DBC.Locale "$DBC_LOCALE"; fi
    if [ "${PACKET_LOG:-0}" = 1 ]; then setkey "$f" PacketLogFile '"World.pkt"'; fi
    setkey "$f" Ra.Enable 0
    if [ "${SOAP_ENABLED:-0}" = 1 ]; then
        setkey "$f" SOAP.Enabled 1
        setkey "$f" SOAP.IP '"0.0.0.0"'
        setkey "$f" SOAP.Port 7878
    else
        setkey "$f" SOAP.Enabled 0
    fi
    apply_overrides "$f" worldserver
}

configure_bnetserver() {
    f="$ETC/bnetserver.conf"
    cp "$ETC/bnetserver.conf.dist" "$f"
    common_keys "$f"
    setkey "$f" LoginDatabaseInfo "$(auth_db_info)"
    # the auth updates are the world servers' (Updates.EnableDatabases has 1 on theirs)
    setkey "$f" Updates.EnableDatabases 0
    setkey "$f" BattlenetPort "${LOGIN_PORT:-1119}"
    setkey "$f" LoginREST.Port "${LOGIN_REST_PORT:-8081}"
    setkey "$f" LoginREST.ExternalAddress "${LOGIN_HOSTNAME:-$PUBLIC_ADDRESS}"
    setkey "$f" LoginREST.LocalAddress "${LOGIN_HOSTNAME:-$REALM_LOCAL_ADDRESS}"
    # The deployment's own certificate (its forever-certs Secret) where one is mounted, else the self-signed one
    # upstream ships
    if [ -f "$CERTS/forever.cert.pem" ] && [ -f "$CERTS/forever.key.pem" ]; then
        setkey "$f" CertificatesFile "\"$CERTS/forever.cert.pem\""
        setkey "$f" PrivateKeyFile "\"$CERTS/forever.key.pem\""
    else
        setkey "$f" CertificatesFile "\"$BIN/bnetserver.cert.pem\""
        setkey "$f" PrivateKeyFile "\"$BIN/bnetserver.key.pem\""
    fi
    apply_overrides "$f" bnetserver
}

configure_authserver() {
    f="$ETC/authserver.conf"
    cp "$ETC/authserver.conf.dist" "$f"
    common_keys "$f"
    setkey "$f" LoginDatabaseInfo "$(auth_db_info)"
    setkey "$f" Updates.EnableDatabases 0
    setkey "$f" RealmServerPort "${LOGIN_PORT:-3724}"
    apply_overrides "$f" authserver
}

check_data() {
    for d in dbc maps vmaps; do
        [ -d "$ROOT/data/$d" ] || die "$ROOT/data/$d is missing: extract the game data from your client first (extract.sh)"
    done
}

# realm_row: this realm's row in the auth database's realmlist, kept to the environment (name, addresses, port, type).
# Fails while the table is not there yet. On a new auth database the world server's first start creates the table
# and realm 1; a realm of another id gets its row here, with the first realm's build. Only columns every branch has:
# 3.3.5's realmlist has no Region, Battlegroup, address3 or address4, which keep their defaults on the others.
realm_row() {
    realms="\`${AUTH_DB}\`.realmlist"
    [ "$(auth_q "SELECT COUNT(*) FROM information_schema.tables WHERE table_schema='${AUTH_DB}' AND table_name='realmlist'")" = 1 ] \
        || return 1
    name="$(printf '%s' "$REALM_NAME" | sed "s/'/''/g")"
    if [ "$(auth_q "SELECT COUNT(*) FROM ${realms} WHERE id=${REALM_ID}")" = 0 ]; then
        say "adding realm ${REALM_ID} (${REALM_NAME}) to ${AUTH_DB}.realmlist"
        auth_q "INSERT INTO ${realms} (id, name, address, localAddress, localSubnetMask, port, icon, flag, timezone, gamebuild)
            SELECT ${REALM_ID}, '${name}', '${PUBLIC_ADDRESS}', '${REALM_LOCAL_ADDRESS}', '${REALM_LOCAL_SUBNET_MASK}',
                   ${WORLD_PORT}, $(game_type), 2, COALESCE(MIN(r.timezone), 1), COALESCE(MIN(r.gamebuild), 0)
            FROM (SELECT timezone, gamebuild FROM ${realms} ORDER BY id LIMIT 1) r"
    fi
    auth_q "UPDATE ${realms} SET name='${name}', address='${PUBLIC_ADDRESS}', localAddress='${REALM_LOCAL_ADDRESS}',
        localSubnetMask='${REALM_LOCAL_SUBNET_MASK}', port=${WORLD_PORT}, icon=$(game_type) WHERE id=${REALM_ID}" \
        || die "could not update realm ${REALM_ID}: REALM_NAME must differ from every other realm's name"
    say "realm ${REALM_ID}: ${REALM_NAME}, ${REALM_TYPE}, ${PUBLIC_ADDRESS}:${WORLD_PORT}"
}

# print_conf <file>: its settings without the comments, the database passwords masked
print_conf() {
    grep -Ev '^[[:space:]]*(#|$)' "$1" | sed -E 's/^([A-Za-z]*DatabaseInfo = "[^;]*;[^;]*;[^;]*;)[^;]*;/\1********;/'
}

server="${1:-worldserver}"
case "$server" in
    worldserver)
        shift || true
        check_env
        configure_worldserver
        check_data
        wait_for_mysql
        # a new auth database has no realmlist until this world server's updater makes it: the next start sets the row
        realm_row || say "${AUTH_DB}.realmlist is not set up yet (first start): the auth updates create it"
        exec "$BIN/worldserver" -c "$ETC/worldserver.conf" "$@"
        ;;
    bnetserver | authserver)
        shift || true
        [ -x "$BIN/$server" ] || die "this image has no $server; its login server is $(cd "$BIN" && ls bnetserver authserver 2>/dev/null)"
        check_env
        "configure_$server"
        wait_for_mysql
        say "waiting for ${AUTH_DB}.realmlist (the world server's first start creates it)..."
        trap 'say "stopped while waiting for the realm list"; exit 143' TERM INT
        until realm_row 2>/dev/null; do sleep 5; done
        trap - TERM INT
        exec "$BIN/$server" -c "$ETC/$server.conf" "$@"
        ;;
    extract)
        shift || true
        exec /usr/local/bin/extract.sh "$@"
        ;;
    configure)
        [ -n "${2:-}" ] || die "usage: entrypoint.sh configure worldserver|bnetserver|authserver"
        case "$2" in worldserver | bnetserver | authserver) ;; *) die "no such server: $2" ;; esac
        [ -f "$ETC/$2.conf.dist" ] || die "this image has no $2"
        check_env
        "configure_$2"
        print_conf "$ETC/$2.conf"
        ;;
    *)
        exec "$@"
        ;;
esac
