#!/bin/bash
# Runs once, on the first start of an empty MySQL volume.
# Creates the 4 empty databases and the bots' shared one (worldserver's auto-setup then fills them without asking)
# and the TrinityCore user. The names are the realm's (AUTH_DB, CHARACTERS_DB, WORLD_DB, HOTFIXES_DB, PLAYERBOT_DB;
# defaults auth, characters, world, hotfixes, playerbot), the same variables the entrypoint reads.
# A further realm on the same MySQL needs its own databases created and granted the same way, as root.
set -e
: "${AUTH_DB:=auth}" "${CHARACTERS_DB:=characters}" "${WORLD_DB:=world}" "${HOTFIXES_DB:=hotfixes}" "${PLAYERBOT_DB:=playerbot}"
for db in "$AUTH_DB" "$CHARACTERS_DB" "$WORLD_DB" "$HOTFIXES_DB" "$PLAYERBOT_DB"; do
    [[ "$db" =~ ^[A-Za-z0-9_]{1,64}$ ]] || { echo "01-trinity.sh: bad database name '$db'" >&2; exit 1; }
done
mysql --protocol=socket -uroot -p"$MYSQL_ROOT_PASSWORD" <<SQL
CREATE DATABASE IF NOT EXISTS \`${AUTH_DB}\`       DEFAULT CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
CREATE DATABASE IF NOT EXISTS \`${CHARACTERS_DB}\` DEFAULT CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
CREATE DATABASE IF NOT EXISTS \`${WORLD_DB}\`      DEFAULT CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
CREATE DATABASE IF NOT EXISTS \`${HOTFIXES_DB}\`   DEFAULT CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
CREATE DATABASE IF NOT EXISTS \`${PLAYERBOT_DB}\`  DEFAULT CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
CREATE USER IF NOT EXISTS '${DB_USER}'@'%' IDENTIFIED BY '${DB_PASSWORD}';
GRANT ALL PRIVILEGES ON \`${AUTH_DB}\`.*       TO '${DB_USER}'@'%';
GRANT ALL PRIVILEGES ON \`${CHARACTERS_DB}\`.* TO '${DB_USER}'@'%';
GRANT ALL PRIVILEGES ON \`${WORLD_DB}\`.*      TO '${DB_USER}'@'%';
GRANT ALL PRIVILEGES ON \`${HOTFIXES_DB}\`.*   TO '${DB_USER}'@'%';
GRANT ALL PRIVILEGES ON \`${PLAYERBOT_DB}\`.*  TO '${DB_USER}'@'%';
FLUSH PRIVILEGES;
SQL
