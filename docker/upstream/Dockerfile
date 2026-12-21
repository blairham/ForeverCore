# An upstream TrinityCore flavor (master, 3.3.5, cata_classic, wotlk_classic) at a pinned commit, for
# blairham/ForeverDeploy's flavors: world server, its login server (bnetserver, or authserver on 3.3.5) and the data
# extractors, in one image. Nothing of ForeverCore goes in: the sources come from TrinityCore/TrinityCore at TC_COMMIT,
# the world database from the TDB release at TDB_URL. docker/upstream/flavors/<flavor>.env pins both; the workflow
# "Upstream images" passes them. The build context is this folder alone (the entrypoint and the extractor script):
#   docker buildx build --platform linux/arm64 $(sed -nE 's/^(TC_BRANCH|TC_COMMIT|TDB_URL)=/--build-arg &/p' \
#     docker/upstream/flavors/wotlk-335.env) -t trinitycore-wotlk-335 docker/upstream
#
# Stage 1 (source): the pinned commit. Stage 2 (build): compile. Stage 3 (tdb): the world database release, checked
# against the file name the sources expect. Stage 4: the runtime image.

ARG UBUNTU_VERSION=24.04

############################ source ############################
FROM ubuntu:${UBUNTU_VERSION} AS source

ARG DEBIAN_FRONTEND=noninteractive
RUN apt-get update && apt-get install -y --no-install-recommends ca-certificates git \
    && rm -rf /var/lib/apt/lists/*

ARG TC_REPOSITORY=https://github.com/TrinityCore/TrinityCore.git
ARG TC_COMMIT
ARG TC_BRANCH=
# A pinned commit only: a branch name would build whatever the branch is today.
RUN case "${TC_COMMIT}" in \
        [0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f]*) ;; \
        *) echo "TC_COMMIT must be a commit id (docker/upstream/flavors/<flavor>.env), got '${TC_COMMIT}'" >&2; exit 1 ;; \
    esac \
    && git init -q /src/TrinityCore \
    && git -C /src/TrinityCore fetch -q --depth 1 "${TC_REPOSITORY}" "${TC_COMMIT}" \
    && git -C /src/TrinityCore checkout -q FETCH_HEAD \
    && git -C /src/TrinityCore log -1 --format='%H %ci' > /src/revision \
    && cat /src/revision \
    && rm -rf /src/TrinityCore/.git

############################ build ############################
FROM ubuntu:${UBUNTU_VERSION} AS build

ARG DEBIAN_FRONTEND=noninteractive
RUN apt-get update && apt-get install -y --no-install-recommends \
        ca-certificates cmake make gcc g++ clang ccache \
        libmysqlclient-dev libssl-dev libbz2-dev libreadline-dev libncurses-dev libboost-all-dev \
    && rm -rf /var/lib/apt/lists/*

COPY --from=source /src /src

# BUILD_JOBS: lower it on small machines (GCC needs ~2 GB RAM per job on the biggest files)
ARG BUILD_JOBS=4
# TOOLS=1: also the data extractors (mapextractor, vmap4extractor, vmap4assembler, mmaps_generator): extract.sh
ARG TOOLS=1
ARG TC_BRANCH=
ARG TC_COMMIT
# ccache in a BuildKit cache mount, one per branch: a rebuild of a newer commit recompiles only what changed
ENV CCACHE_DIR=/root/.ccache \
    CCACHE_BASEDIR=/src/TrinityCore \
    CCACHE_MAXSIZE=15G \
    CCACHE_COMPILERCHECK=content \
    CCACHE_SLOPPINESS=include_file_ctime,include_file_mtime,time_macros
WORKDIR /src/TrinityCore/build
RUN --mount=type=cache,id=trinitycore-${TC_BRANCH}-ccache,target=/root/.ccache \
    set -e; read -r hash date time zone < /src/revision; \
    cmake .. \
        -DCMAKE_BUILD_TYPE=Release \
        -DCMAKE_INSTALL_PREFIX=/opt/trinitycore \
        -DTOOLS="${TOOLS}" \
        -DWITH_WARNINGS=0 \
        -DWITHOUT_GIT=1 \
        "-DREV_HASH=$(echo "$hash" | cut -c1-12)" \
        "-DREV_DATE=${date} ${time} ${zone}" \
        "-DREV_BRANCH=${TC_BRANCH}" \
        -DUSE_COREPCH=0 \
        -DUSE_SCRIPTPCH=0 \
        -DCMAKE_C_COMPILER_LAUNCHER=ccache \
        -DCMAKE_CXX_COMPILER_LAUNCHER=ccache \
    && ccache -z \
    && make -j"${BUILD_JOBS}" \
    && make install \
    && ccache -s

# CascLib opens every CASC file O_RDWR on Linux, which fails (EROFS) on a read-only client mount; the extractors only
# read, so fall back to O_RDONLY (as ForeverCore's docker/Dockerfile does). 3.3.5 reads MPQs and has no CascLib.
RUN --mount=type=cache,id=trinitycore-${TC_BRANCH}-ccache,target=/root/.ccache \
    f=/src/TrinityCore/dep/CascLib/src/common/FileStream.cpp; \
    if [ -f "$f" ] && [ "${TOOLS}" = 1 ]; then \
        sed -i 's|handle = open(szFileName, oflag \| O_LARGEFILE);|handle = open(szFileName, oflag \| O_LARGEFILE);\n        if(handle == -1 \&\& oflag == O_RDWR \&\& (errno == EROFS \|\| errno == EACCES))\n            handle = open(szFileName, O_RDONLY \| O_LARGEFILE);|' "$f" \
        && grep -q "errno == EROFS" "$f" \
        && make -j"${BUILD_JOBS}" && make install; \
    fi

# What the database updater and the runtime stage need to know about these sources
RUN sed -n 's/^#define DATABASE_FULL_DATABASE *"\(.*\)"/\1/p; s/^#define DATABASE_HOTFIXES_DATABASE *"\(.*\)"/\1/p' \
        /src/TrinityCore/revision_data.h.in.cmake > /src/tdb-files \
    && echo "the sources expect:" && cat /src/tdb-files \
    && test -s /src/tdb-files

############################ database release ############################
FROM ubuntu:${UBUNTU_VERSION} AS tdb

ARG DEBIAN_FRONTEND=noninteractive
RUN apt-get update && apt-get install -y --no-install-recommends ca-certificates curl p7zip-full \
    && rm -rf /var/lib/apt/lists/*

ARG TDB_URL
COPY --from=build /src/tdb-files /tdb-files
WORKDIR /tdb
# The release must hold every file the sources name (TDB_full_world_*, and TDB_full_hotfixes_* where there is a
# hotfixes database): another release would set the world up at a revision the updater does not expect.
RUN test -n "${TDB_URL}" \
    && curl -fL --retry 3 -o tdb.7z "${TDB_URL}" \
    && 7z e -y tdb.7z '*.sql' -r >/dev/null \
    && rm tdb.7z \
    && while read -r f; do \
           [ -f "/tdb/$f" ] || { echo "TDB_URL has no $f, which these sources expect; it has: $(ls /tdb)" >&2; exit 1; }; \
       done < /tdb-files \
    && ls -la /tdb

############################ runtime ############################
FROM ubuntu:${UBUNTU_VERSION}

ARG DEBIAN_FRONTEND=noninteractive
# mysql-client is required: the TrinityCore DB updater shells out to the `mysql` binary
RUN apt-get update && apt-get install -y --no-install-recommends \
        ca-certificates tzdata mysql-client tini \
        libmysqlclient21 libssl3t64 libbz2-1.0 libreadline8t64 libncurses6 \
        libboost-filesystem1.83.0 libboost-program-options1.83.0 libboost-regex1.83.0 \
        libboost-locale1.83.0 libboost-thread1.83.0 libboost-iostreams1.83.0 \
    && rm -rf /var/lib/apt/lists/*

COPY --from=build /opt/trinitycore /opt/trinitycore
# The updater looks for sql/ under the source directory baked in at build time
COPY --from=build /src/TrinityCore/sql /src/TrinityCore/sql
COPY --from=build /src/revision /opt/trinitycore/revision
# worldserver's auto-setup imports TDB_full_*.sql from its working directory
COPY --from=tdb /tdb/ /opt/trinitycore/bin/
COPY entrypoint.sh extract.sh /usr/local/bin/
RUN chmod +x /usr/local/bin/entrypoint.sh /usr/local/bin/extract.sh \
    && mkdir -p /opt/trinitycore/data /opt/trinitycore/logs /opt/trinitycore/certs /opt/trinitycore/overrides \
    && ls /opt/trinitycore/bin

ENV LD_LIBRARY_PATH=/opt/trinitycore/lib
WORKDIR /opt/trinitycore/bin
# tini as PID 1: it forwards a stop signal to the entrypoint's process group and reaps zombies
ENTRYPOINT ["/usr/bin/tini", "-g", "--", "/usr/local/bin/entrypoint.sh"]
CMD ["worldserver"]
