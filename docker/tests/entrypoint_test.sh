#!/bin/bash
# Checks the realm settings docker/entrypoint.sh writes, without a database or the image:
#   bash docker/tests/entrypoint_test.sh
# It sources the entrypoint (which then defines its functions and stops), points it at a scratch directory holding
# the repository's worldserver.conf.dist, and reads back the keys configure_worldserver wrote. register_realm runs
# against stand-ins for mysql_q and auth_q that record the SQL they are given, and which server it went to.
set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO="$(cd "$HERE/../.." && pwd)"
ENTRYPOINT="$REPO/docker/entrypoint.sh"
DIST="$REPO/src/server/worldserver/worldserver.conf.dist"
SCHEMA="$REPO/sql/playerbot_shared/playerbot_shared_schema.sql"

failures=0
checks=0
fail() { echo "FAIL: $*"; failures=$((failures + 1)); }

# value <file> <key>: the value of "key = value" (the last one, as the config reader takes it)
value() { awk -v k="$2" 'index($0, k) == 1 && substr($0, length(k) + 1) ~ /^[ \t]*=/ { sub(/^[^=]*=[ \t]*/, ""); v = $0 } END { print v }' "$1"; }

expect() { # expect <what> <want> <got>
    checks=$((checks + 1))
    [ "$2" = "$3" ] || fail "$1: want [$2], got [$3]"
}

# run_configure <dir> [VAR=value ...]: configure_worldserver in a clean environment with these variables
run_configure() {
    local dir="$1"; shift
    mkdir -p "$dir/etc" "$dir/overrides" "$dir/data"
    cp "$DIST" "$dir/etc/worldserver.conf.dist"
    env -i PATH="$PATH" HOME="$dir" DB_PASSWORD=secret BOT_BRIDGE_DIR="$dir/bridge" "$@" bash -c '
        set -euo pipefail
        source "$1"
        ROOT="$2"; ETC="$2/etc"; OVERRIDES="$2/overrides"
        check_realm_env
        configure_worldserver
    ' _ "$ENTRYPOINT" "$dir" >"$dir/out.log" 2>&1
}

db() { echo "\"mysql;3306;trinity;secret;$1\""; }

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

# --- defaults: what the image has always written (realm 70, PvE, 8085, standard database names)
d="$TMP/defaults"
run_configure "$d" || fail "defaults: configure_worldserver failed: $(cat "$d/out.log")"
f="$d/etc/worldserver.conf"
expect "defaults RealmID" 70 "$(value "$f" RealmID)"
expect "defaults WorldServerPort" 8085 "$(value "$f" WorldServerPort)"
expect "defaults GameType" 0 "$(value "$f" GameType)"
expect "defaults Realm.CfgContentSetID" 137 "$(value "$f" Realm.CfgContentSetID)"
expect "defaults Realm.SuperDistrictID" 2 "$(value "$f" Realm.SuperDistrictID)"
expect "defaults LoginDatabaseInfo" "$(db auth)" "$(value "$f" LoginDatabaseInfo)"
expect "defaults WorldDatabaseInfo" "$(db world)" "$(value "$f" WorldDatabaseInfo)"
expect "defaults CharacterDatabaseInfo" "$(db characters)" "$(value "$f" CharacterDatabaseInfo)"
expect "defaults HotfixDatabaseInfo" "$(db hotfixes)" "$(value "$f" HotfixDatabaseInfo)"
expect "defaults Playerbot.SharedDatabase" '"playerbot"' "$(value "$d/etc/worldserver.conf.d/zzz-docker.conf" Playerbot.SharedDatabase)"
expect "defaults: one RealmID line" 1 "$(grep -c '^RealmID[ \t]*=' "$f")"
expect "defaults: one GameType line" 1 "$(grep -c '^GameType[ \t]*=' "$f")"
expect "defaults Updates.EnableDatabases" 15 "$(value "$f" Updates.EnableDatabases)"

# --- central login: the auth database on another server; this realm leaves its updates to the login's own realm
d="$TMP/central"
run_configure "$d" AUTH_DB_HOST=login.example AUTH_DB_PORT=13306 AUTH_DB_USER=realm AUTH_DB_PASSWORD=other \
    || fail "central: configure_worldserver failed: $(cat "$d/out.log")"
f="$d/etc/worldserver.conf"
expect "central LoginDatabaseInfo" '"login.example;13306;realm;other;auth"' "$(value "$f" LoginDatabaseInfo)"
expect "central CharacterDatabaseInfo" "$(db characters)" "$(value "$f" CharacterDatabaseInfo)"
expect "central WorldDatabaseInfo" "$(db world)" "$(value "$f" WorldDatabaseInfo)"
expect "central Updates.EnableDatabases (no auth updates)" 14 "$(value "$f" Updates.EnableDatabases)"
d="$TMP/central-updates"
run_configure "$d" AUTH_DB_HOST=login.example AUTH_UPDATES=1 || fail "central AUTH_UPDATES=1: $(cat "$d/out.log")"
expect "central AUTH_UPDATES=1 Updates.EnableDatabases" 15 "$(value "$d/etc/worldserver.conf" Updates.EnableDatabases)"
d="$TMP/same-host"
run_configure "$d" AUTH_DB_HOST=mysql AUTH_DB_PASSWORD=secret || fail "same host: $(cat "$d/out.log")"
expect "auth on the realm's own server Updates.EnableDatabases" 15 "$(value "$d/etc/worldserver.conf" Updates.EnableDatabases)"

# --- a second realm: every realm variable set
d="$TMP/second"
run_configure "$d" REALM_ID=71 REALM_TYPE=pvp WORLD_PORT=8095 AUTH_DB=auth_x CHARACTERS_DB=characters_pvp \
    WORLD_DB=world_pvp HOTFIXES_DB=hotfixes_pvp PLAYERBOT_DB=playerbot_pvp \
    || fail "second realm: configure_worldserver failed: $(cat "$d/out.log")"
f="$d/etc/worldserver.conf"
expect "second RealmID" 71 "$(value "$f" RealmID)"
expect "second WorldServerPort" 8095 "$(value "$f" WorldServerPort)"
expect "second GameType" 1 "$(value "$f" GameType)"
expect "second Realm.CfgContentSetID" 136 "$(value "$f" Realm.CfgContentSetID)"
expect "second Realm.SuperDistrictID" 1 "$(value "$f" Realm.SuperDistrictID)"
expect "second LoginDatabaseInfo" "$(db auth_x)" "$(value "$f" LoginDatabaseInfo)"
expect "second WorldDatabaseInfo" "$(db world_pvp)" "$(value "$f" WorldDatabaseInfo)"
expect "second CharacterDatabaseInfo" "$(db characters_pvp)" "$(value "$f" CharacterDatabaseInfo)"
expect "second HotfixDatabaseInfo" "$(db hotfixes_pvp)" "$(value "$f" HotfixDatabaseInfo)"
expect "second Playerbot.SharedDatabase" '"playerbot_pvp"' "$(value "$d/etc/worldserver.conf.d/zzz-docker.conf" Playerbot.SharedDatabase)"

# --- every realm type: GameType (RealmType in src/server/shared/Realm/Realm.h), content set, super district
for row in "pve 0 137 2" "pvp 1 136 1" "rp 6 138 3" "rppvp 8 138 3"; do
    read -r type game content district <<<"$row"
    d="$TMP/type-$type"
    run_configure "$d" REALM_TYPE="$type" || fail "REALM_TYPE=$type: configure_worldserver failed: $(cat "$d/out.log")"
    f="$d/etc/worldserver.conf"
    expect "REALM_TYPE=$type GameType" "$game" "$(value "$f" GameType)"
    expect "REALM_TYPE=$type Realm.CfgContentSetID" "$content" "$(value "$f" Realm.CfgContentSetID)"
    expect "REALM_TYPE=$type Realm.SuperDistrictID" "$district" "$(value "$f" Realm.SuperDistrictID)"
done

# --- overrides/worldserver.conf still wins over the environment
d="$TMP/override"
mkdir -p "$d/overrides"
printf 'GameType = 16\n' >"$d/overrides/worldserver.conf"
run_configure "$d" REALM_TYPE=pvp || fail "override: configure_worldserver failed: $(cat "$d/out.log")"
expect "overrides win over REALM_TYPE" 16 "$(value "$d/etc/worldserver.conf" GameType)"

# --- bad values stop the start
for bad in REALM_TYPE=hardcore REALM_TYPE=PvP REALM_ID=0 REALM_ID=-1 REALM_ID=7x WORLD_PORT=0 WORLD_PORT=70000 \
    "CHARACTERS_DB=characters\`; DROP" "PLAYERBOT_DB=a b" "WORLD_DB=world-pvp" AUTH_UPDATES=2 AUTH_DB_PORT=x REALM_SECURITY=4 REALM_SECURITY=gm; do
    d="$TMP/bad"
    rm -rf "$d"
    checks=$((checks + 1))
    if run_configure "$d" "$bad"; then
        fail "$bad was accepted"
    fi
done

# --- the bots' schema import names PLAYERBOT_DB
got="$(PLAYERBOT_DB=playerbot_pvp DB_PASSWORD=x bash -c 'source "$1"; playerbot_schema_sql "$2"' _ "$ENTRYPOINT" "$SCHEMA" \
    | grep -E '^(CREATE DATABASE|USE) ' | grep -oE '`[a-z_]+`' | sort -u | tr '\n' ' ')"
expect "schema import database" '`playerbot_pvp` ' "$got"
got="$(DB_PASSWORD=x bash -c 'source "$1"; playerbot_schema_sql "$2"' _ "$ENTRYPOINT" "$SCHEMA" | cmp - "$SCHEMA" && echo same)"
expect "schema import unchanged with the default name" same "$got"

# --- register_realm: the SQL it sends (mysql_q and auth_q replaced by recorders; the realm row does not exist yet)
register() { # register <answer to "row exists"> [VAR=value ...]
    local exists="$1"; shift
    env -i PATH="$PATH" DB_PASSWORD=x SQL_LOG="$TMP/sql.log" ROW_EXISTS="$exists" "$@" bash -c '
        source "$1"
        record() {
            echo "$1" | tr -s " \n" " " >>"$SQL_LOG"; echo >>"$SQL_LOG"
            case "$1" in
                *information_schema.columns*) echo 1 ;;
                "SELECT COUNT(*) FROM"*) echo "$ROW_EXISTS" ;;
            esac
        }
        mysql_q() { echo "realm-server: $1" >>"$SQL_LOG.realm"; record "$1"; }
        auth_q() { record "$1"; }
        register_realm >/dev/null
    ' _ "$ENTRYPOINT"
}
rm -f "$TMP/sql.log"
register 0 REALM_ID=71 REALM_TYPE=rp WORLD_PORT=8105 REALM_NAME="Forever RP" PUBLIC_ADDRESS=game.example AUTH_DB=auth
checks=$((checks + 1))
grep -q "INSERT INTO \`auth\`.realmlist .*SELECT 71, 'Forever RP', 'game.example', .*, 8105, 6, 2, .*, 138 FROM" "$TMP/sql.log" \
    || fail "register_realm: no INSERT of realm 71: $(cat "$TMP/sql.log")"
checks=$((checks + 1))
grep -q "UPDATE \`auth\`.realmlist SET port=8105, icon=6, contentSetId=138 WHERE id=71" "$TMP/sql.log" \
    || fail "register_realm: no port/icon/contentSetId UPDATE: $(cat "$TMP/sql.log")"
checks=$((checks + 1))
grep -q "SET name='Forever RP', address='game.example'" "$TMP/sql.log" || fail "register_realm: no address UPDATE with PUBLIC_ADDRESS set"

# defaults, row present, no PUBLIC_ADDRESS (docker compose's worldserver): only port/icon/content set, at their old values
rm -f "$TMP/sql.log"
register 1
checks=$((checks + 1))
grep -q INSERT "$TMP/sql.log" && fail "register_realm inserted an existing realm"
checks=$((checks + 1))
grep -q "address=" "$TMP/sql.log" && fail "register_realm wrote the address without PUBLIC_ADDRESS in its environment"
checks=$((checks + 1))
grep -q "UPDATE \`auth\`.realmlist SET port=8085, icon=0, contentSetId=137 WHERE id=70" "$TMP/sql.log" \
    || fail "register_realm defaults: $(cat "$TMP/sql.log")"

checks=$((checks + 1))
grep -q allowedSecurityLevel "$TMP/sql.log" && fail "register_realm changed allowedSecurityLevel without REALM_SECURITY"

# a test realm on the central login: REALM_SECURITY closes it to players; the realm list goes to the auth server only
rm -f "$TMP/sql.log" "$TMP/sql.log.realm"
register 0 REALM_ID=74 REALM_NAME="Forever Test" PUBLIC_ADDRESS=127.0.0.1 REALM_SECURITY=3 AUTH_DB_HOST=login.example
checks=$((checks + 1))
grep -q "UPDATE \`auth\`.realmlist SET allowedSecurityLevel=3 WHERE id=74" "$TMP/sql.log" \
    || fail "register_realm: no allowedSecurityLevel UPDATE: $(cat "$TMP/sql.log")"
checks=$((checks + 1))
[ -s "$TMP/sql.log.realm" ] && fail "register_realm sent realm list SQL to the realm's own server: $(cat "$TMP/sql.log.realm")"

# REALM_GROUP: the realm's battlegroup (its group, one sub-region in the game), on a new row and on every start
rm -f "$TMP/sql.log" "$TMP/sql.log.realm"
register 0 REALM_ID=80 REALM_NAME=PTR PUBLIC_ADDRESS=127.0.0.1 REALM_GROUP=2 AUTH_DB_HOST=login.example
checks=$((checks + 1))
grep -q "UPDATE \`auth\`.realmlist SET Battlegroup=2 WHERE id=80" "$TMP/sql.log" \
    || fail "register_realm: no Battlegroup UPDATE: $(cat "$TMP/sql.log")"
checks=$((checks + 1))
d="$TMP/badgroup"
run_configure "$d" REALM_GROUP=0 && fail "REALM_GROUP=0 accepted"

# --- WORLD_UPDATES: one realm of a group applies the shared world and hotfixes updates (blairham/ForeverDeploy#53)
for row in "1 1 15" "0 1 3" "0 0 2" "1 0 14"; do
    read -r world auth want <<<"$row"
    d="$TMP/world-updates-$world-$auth"
    run_configure "$d" WORLD_UPDATES="$world" AUTH_UPDATES="$auth" \
        || fail "WORLD_UPDATES=$world AUTH_UPDATES=$auth: configure_worldserver failed: $(cat "$d/out.log")"
    expect "WORLD_UPDATES=$world AUTH_UPDATES=$auth Updates.EnableDatabases" "$want" \
        "$(value "$d/etc/worldserver.conf" Updates.EnableDatabases)"
done
checks=$((checks + 1))
run_configure "$TMP/world-updates-bad" WORLD_UPDATES=2 && fail "WORLD_UPDATES=2 accepted"

# missing_updates: the image's update files (in the include directories) that <db>.updates does not record yet.
# mysql_q is a stand-in: RECORDED lists the applied names; NO_TABLES=1 answers as a database with no updater tables.
src="$TMP/src"
mkdir -p "$src/sql/updates/world/master" "$src/sql/custom/world"
touch "$src/sql/updates/world/master/2026_01_01_00_world.sql" "$src/sql/updates/world/master/2026_01_02_00_world.sql" \
    "$src/sql/custom/world/2026_01_03_00_world_forever_x.sql" "$src/sql/custom/world/README.md"
missing() { # missing <recorded names, space-separated> [VAR=value ...]
    local recorded="$1"; shift
    env -i PATH="$PATH" DB_PASSWORD=x SOURCE_DIR="$src" RECORDED="$recorded" "$@" bash -c '
        source "$1"
        mysql_q() {
            [ "${NO_TABLES:-0}" = 0 ] || return 1
            case "$1" in
                *updates_include*) printf "%s\n" "\$/sql/updates/world" "\$/sql/custom/world" "\$/sql/old/gone/world" ;;
                *) printf "%s\n" $RECORDED ;;
            esac
        }
        missing_updates world
    ' _ "$ENTRYPOINT"
}
all="2026_01_01_00_world.sql 2026_01_02_00_world.sql 2026_01_03_00_world_forever_x.sql"
expect "missing_updates: all applied" 0 "$(missing "$all")"
expect "missing_updates: all applied, and older files the image no longer has" 0 "$(missing "$all 2020_01_01_00_world.sql")"
expect "missing_updates: the image's newest file not applied" 1 "$(missing "2026_01_01_00_world.sql 2026_01_02_00_world.sql")"
expect "missing_updates: none applied" 3 "$(missing "")"
expect "missing_updates: no updater tables yet" "" "$(missing "" NO_TABLES=1)"

# wait_world_updates returns at once when nothing is missing, and when this realm applies the updates itself
for world in 0 1; do
    checks=$((checks + 1))
    env -i PATH="$PATH" DB_PASSWORD=x SOURCE_DIR="$src" WORLD_UPDATES="$world" RECORDED="$all" \
        timeout 10 bash -c 'source "$1"; mysql_q() { case "$1" in *updates_include*) echo "\$/sql/updates/world"; echo "\$/sql/custom/world" ;; *) printf "%s\n" $RECORDED ;; esac; }; wait_world_updates' \
        _ "$ENTRYPOINT" >/dev/null || fail "wait_world_updates WORLD_UPDATES=$world did not return"
done
# and waits while one is missing
checks=$((checks + 1))
env -i PATH="$PATH" DB_PASSWORD=x SOURCE_DIR="$src" WORLD_UPDATES=0 RECORDED="2026_01_01_00_world.sql" \
    timeout 3 bash -c 'source "$1"; mysql_q() { case "$1" in *updates_include*) echo "\$/sql/updates/world" ;; *) printf "%s\n" $RECORDED ;; esac; }; wait_world_updates' \
    _ "$ENTRYPOINT" >/dev/null && fail "wait_world_updates started with an update missing"

if [ "$failures" -gt 0 ]; then
    echo "$failures of $checks checks failed"
    exit 1
fi
echo "ok: $checks checks"
