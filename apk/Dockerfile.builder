# Build environment for the wazuh-agent .apk (run via apk/build.sh)
ARG ALPINE_VERSION=3.22
FROM alpine:${ALPINE_VERSION}
RUN apk add --no-cache alpine-sdk sudo \
      build-base bash curl cmake automake autoconf libtool linux-headers openssl-dev \
      python3 gettext-dev git perl patch clang llvm elfutils-dev zlib-dev zstd-dev \
      argp-standalone expat-dev procps \
 && addgroup -S wazuh \
 && adduser -S -D -H -G wazuh -h /var/ossec -s /sbin/nologin wazuh
WORKDIR /build
