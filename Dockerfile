# syntax=docker/dockerfile:1
# Wazuh agent built from source on Alpine Linux (musl).
# Wazuh stopped publishing Alpine packages after 4.8.2; this image builds current releases.
ARG ALPINE_VERSION=3.22

############################ build ############################
FROM alpine:${ALPINE_VERSION} AS build
ARG WAZUH_VERSION=4.14.11
ARG WAZUH_UID=1000
ARG WAZUH_GID=1000

RUN apk add --no-cache \
      build-base bash curl ca-certificates cmake automake autoconf libtool \
      linux-headers openssl-dev python3 gettext-dev procps git perl patch \
      clang llvm elfutils-dev zlib-dev zstd-dev argp-standalone expat-dev \
 && addgroup -S -g ${WAZUH_GID} wazuh \
 && adduser  -S -D -H -u ${WAZUH_UID} -G wazuh -h /var/ossec -s /sbin/nologin wazuh

WORKDIR /build
RUN curl -fsSL "https://github.com/wazuh/wazuh/archive/refs/tags/v${WAZUH_VERSION}.tar.gz" \
      | tar -xz --strip-components=1

# musl lacks some glibc-only interfaces used by the inventory (data_provider) code.
COPY musl/musl_compat.h /build/musl_compat.h
RUN D=src/data_provider/src/extended_sources \
 && for f in $D/wrappers/unix/linux/passwd_wrapper.hpp $D/wrappers/unix/linux/group_wrapper.hpp \
             $D/wrappers/unix/linux/pread_wrapper.hpp $D/users/src/logged_in_users_linux.cpp; do \
      sed -i '1i #include "/build/musl_compat.h"' "$f"; done

# The eBPF helper (libbpf-bootstrap) git-clones its own sources; build it serially first
# so parallel make jobs do not race on the same clone directories. The BPF code needs clang with -g,
# and only the BPF object + skeleton are used (the upstream x86 libmodern.so target cannot compile).
# musl has no GLOB_BRACE/GLOB_ONLYDIR: define them as 0 for the bundled rpm library.
# Berkeley DB (rpm database reader) is not a make dependency of the agent target when building
# from source (upstream uses prebuilt glibc libs), so build it explicitly.
RUN make -C src deps TARGET=agent EXTERNAL_SRC_ONLY=yes \
 && sed -i '1i #ifndef GLOB_BRACE\n#define GLOB_BRACE 0\n#endif\n#ifndef GLOB_ONLYDIR\n#define GLOB_ONLYDIR 0\n#endif /* musl compat */' \
      src/external/rpm/rpmio/rpmglob.c \
 && mkdir -p src/external/libbpf-bootstrap/build \
 && (cd src/external/libbpf-bootstrap/build && cmake -DCMAKE_C_COMPILER=clang -DCMAKE_C_FLAGS=-g .. && make -j1 libbpf-build bpftool-build vmlinux.h && make -j1 change_libbpf_include && test -f modern.bpf.o) \
 && make -C src -j"$(nproc)" TARGET=agent external/libdb/build_unix/.libs/libdb-18.1.a \
 && make -C src -j"$(nproc)" TARGET=agent

RUN { echo 'USER_LANGUAGE="en"'; echo 'USER_NO_STOP="y"'; echo 'USER_INSTALL_TYPE="agent"'; \
      echo 'USER_DIR="/var/ossec"'; echo 'USER_DELETE_DIR="y"'; echo 'USER_ENABLE_ACTIVE_RESPONSE="y"'; \
      echo 'USER_ENABLE_SYSCHECK="y"'; echo 'USER_ENABLE_ROOTCHECK="y"'; echo 'USER_ENABLE_SYSCOLLECTOR="y"'; \
      echo 'USER_ENABLE_SCA="y"'; echo 'USER_UPDATE="n"'; echo 'USER_AGENT_SERVER_IP="CHANGE_MANAGER_IP"'; \
      echo 'USER_AUTO_START="n"'; echo 'USER_CA_STORE="n"'; } > etc/preloaded-vars.conf \
 && ./install.sh \
 && rm -rf /var/ossec/logs/*.log /var/ossec/var/run/* \
 && find /var/ossec -name '*.a' -delete

############################ runtime ############################
FROM alpine:${ALPINE_VERSION}
ARG WAZUH_VERSION=4.14.11
ARG WAZUH_UID=1000
ARG WAZUH_GID=1000

LABEL org.opencontainers.image.title="wazuh-agent-alpine" \
      org.opencontainers.image.description="Wazuh agent ${WAZUH_VERSION} built from source on Alpine Linux" \
      org.opencontainers.image.version="${WAZUH_VERSION}" \
      org.opencontainers.image.licenses="GPL-2.0-only" \
      org.opencontainers.image.source="https://github.com/auguruk/wazuh-agent-alpine"

RUN apk add --no-cache bash procps tini libgcc libstdc++ ca-certificates tzdata \
 && addgroup -S -g ${WAZUH_GID} wazuh \
 && adduser  -S -D -H -u ${WAZUH_UID} -G wazuh -h /var/ossec -s /sbin/nologin wazuh

COPY --from=build /var/ossec /var/ossec
COPY --from=build /etc/ossec-init.conf* /etc/
COPY --chown=root:wazuh --chmod=0660 config/ossec.conf /var/ossec/etc/ossec.conf
COPY --chmod=0755 entrypoint.sh /entrypoint.sh

ENV WAZUH_VERSION=${WAZUH_VERSION}
ENTRYPOINT ["/sbin/tini", "--", "/entrypoint.sh"]
HEALTHCHECK --interval=60s --timeout=10s --start-period=60s \
  CMD /var/ossec/bin/wazuh-control status | grep -q "wazuh-agentd is running"
