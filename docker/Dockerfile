# ForeverCore (WoW Forever client 1.60.1) built from this checkout. Only Docker is needed, from the repository root:
#   docker build -f docker/Dockerfile -t forever-trinitycore .
# (docker compose does the same from docker/docker-compose.yml.)
#
# Stage 1: compile worldserver + bnetserver
# Stage 2: download the Forever database release (world + hotfixes)
# Stage 3: slim runtime image

ARG UBUNTU_VERSION=24.04

############################ build ############################
FROM ubuntu:${UBUNTU_VERSION} AS build

ARG DEBIAN_FRONTEND=noninteractive
RUN apt-get update && apt-get install -y --no-install-recommends \
        ca-certificates cmake make gcc g++ clang ccache \
        libmysqlclient-dev libssl-dev libbz2-dev libreadline-dev libncurses-dev libboost-all-dev \
    && rm -rf /var/lib/apt/lists/*

# Only what CMake reads, so editing docker/ (the entrypoint) or the docs never recompiles the core
WORKDIR /src/TrinityCore
COPY CMakeLists.txt PreLoad.cmake revision_data.h.in.cmake ./
COPY cmake/ cmake/
COPY dep/ dep/
COPY tests/ tests/
COPY sql/ sql/
COPY src/ src/

# BUILD_JOBS: lower it on small machines (GCC needs ~2 GB RAM per job on the biggest files)
ARG BUILD_JOBS=4
# BOTS=1: build the PlayerbotV2 bots into worldserver (forever-bots); 0 = the plain server
ARG BOTS=1
# TOOLS=1: also build mapextractor / vmap4extractor / vmap4assembler / mmaps_generator
ARG TOOLS=1
# REV_*: the commit the sources came from. .git is not in the build context, so without these the server reports
# "rev. unknown 1970-01-01 (Archived branch)". images.yml passes them; for a local build:
#   --build-arg REV_HASH="$(git rev-parse --short=12 HEAD)" --build-arg REV_DATE="$(git show -s --format=%ci)" \
#   --build-arg REV_BRANCH="$(git describe --tags --exact-match 2>/dev/null || git rev-parse --abbrev-ref HEAD)"
ARG REV_HASH=
ARG REV_DATE=
ARG REV_BRANCH=
# ccache: compiled objects persist across builds in a BuildKit cache mount (id forevercore-ccache), so a rebuild
# recompiles only the files a change touched (as the CI build does since #31). Precompiled headers are off because
# ccache cannot reuse objects built through them. The cache lives in the builder, never in the image; clear it with
#   docker builder prune --filter id=forevercore-ccache   (or: docker buildx prune)
ENV CCACHE_DIR=/root/.ccache \
    CCACHE_BASEDIR=/src/TrinityCore \
    CCACHE_MAXSIZE=15G \
    CCACHE_COMPILERCHECK=content \
    CCACHE_SLOPPINESS=include_file_ctime,include_file_mtime,time_macros
WORKDIR /src/TrinityCore/build
RUN --mount=type=cache,id=forevercore-ccache,target=/root/.ccache \
    cmake .. \
        -DCMAKE_BUILD_TYPE=Release \
        -DCMAKE_INSTALL_PREFIX=/opt/trinitycore \
        -DTOOLS=${TOOLS} \
        -DWITH_WARNINGS=0 \
        -DWITHOUT_GIT=1 \
        "-DREV_HASH=${REV_HASH}" \
        "-DREV_DATE=${REV_DATE}" \
        "-DREV_BRANCH=${REV_BRANCH}" \
        -DBUILD_PLAYERBOT_V2=${BOTS} \
        -DUSE_COREPCH=0 \
        -DUSE_SCRIPTPCH=0 \
        -DCMAKE_C_COMPILER_LAUNCHER=ccache \
        -DCMAKE_CXX_COMPILER_LAUNCHER=ccache \
    && ccache -z \
    && make -j"${BUILD_JOBS}" \
    && make install \
    && ccache -s

# CascLib opens every CASC file O_RDWR on Linux, which fails (EROFS) on the read-only client mount used by the
# extractor service. Fall back to O_RDONLY: the extractors only read. (Separate layer: incremental rebuild only.)
RUN --mount=type=cache,id=forevercore-ccache,target=/root/.ccache \
    sed -i 's|handle = open(szFileName, oflag \| O_LARGEFILE);|handle = open(szFileName, oflag \| O_LARGEFILE);\n        if(handle == -1 \&\& oflag == O_RDWR \&\& (errno == EROFS \|\| errno == EACCES))\n            handle = open(szFileName, O_RDONLY \| O_LARGEFILE);|' \
        /src/TrinityCore/dep/CascLib/src/common/FileStream.cpp \
    && grep -q "errno == EROFS" /src/TrinityCore/dep/CascLib/src/common/FileStream.cpp \
    && make -j"${BUILD_JOBS}" \
    && make install

############################ database release ############################
FROM ubuntu:${UBUNTU_VERSION} AS tdb

ARG DEBIAN_FRONTEND=noninteractive
RUN apt-get update && apt-get install -y --no-install-recommends ca-certificates curl p7zip-full \
    && rm -rf /var/lib/apt/lists/*

ARG TDB_URL=https://github.com/Karrz1/ForeverCore/releases/download/forever-tdb-2026-10-14/TDB_full_forever_2026_10_14.7z
WORKDIR /tdb
RUN curl -fL --retry 3 -o tdb.7z "${TDB_URL}" \
    && 7z e -y tdb.7z '*.sql' -r \
    && rm tdb.7z \
    # the dump creates its views with DEFINER=`trinity`@`localhost`: as any other account (e.g. trinity@'%' in the
    # mysql container) that needs SUPER/SET_USER_ID and the import stops (error 1227). Without the clause the views
    # belong to the importing user.
    && sed -i -E 's#/\*!50013 DEFINER=`[^`]*`@`[^`]*` SQL SECURITY DEFINER \*/##' /tdb/*.sql \
    && ! grep -l 'DEFINER=' /tdb/*.sql \
    && ls -la /tdb

############################ bot bridge ############################
# Karrz1's bot bridge (PlayerbotV2): reads the worldserver's bridge folder, asks a language model on an OpenAI-style
# service (Ollama) what each bot says and does, writes the answers back. Standard library only.
#   docker build --target bot-bridge -f docker/Dockerfile .
FROM python:3.12-slim AS bot-bridge
# tini as PID 1 (see the runtime stage): python as PID 1 ignores SIGTERM, and every stop waited out the grace period
RUN apt-get update && apt-get install -y --no-install-recommends tini && rm -rf /var/lib/apt/lists/*
COPY src/modules/PlayerbotV2/tools/bot_bridge_ollama.py /app/bot_bridge_ollama.py
ENV PYTHONUNBUFFERED=1
ENTRYPOINT ["/usr/bin/tini", "-g", "--", "python", "/app/bot_bridge_ollama.py"]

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
# The bots' in-game add-ons, matching this server's bot code (served to players by the ForeverCoreLauncher website)
COPY --from=build /src/TrinityCore/src/modules/PlayerbotV2/Addon /opt/trinitycore/addons
# worldserver's auto-setup imports TDB_full_*.sql from its working directory
COPY --from=tdb /tdb/ /opt/trinitycore/bin/
COPY docker/entrypoint.sh docker/extract.sh /usr/local/bin/
RUN chmod +x /usr/local/bin/entrypoint.sh /usr/local/bin/extract.sh \
    && mkdir -p /opt/trinitycore/data /opt/trinitycore/logs /opt/trinitycore/certs /opt/trinitycore/overrides

ENV LD_LIBRARY_PATH=/opt/trinitycore/lib
WORKDIR /opt/trinitycore/bin
# tini is PID 1: it forwards a stop signal to the entrypoint's whole process group (-g) and reaps zombies. A shell or
# python as PID 1 ignores SIGTERM unless it traps it, so a stop waited out the pod's grace period; the servers
# themselves handle the signal once exec'd.
ENTRYPOINT ["/usr/bin/tini", "-g", "--", "/usr/local/bin/entrypoint.sh"]
CMD ["worldserver"]
