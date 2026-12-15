#!/bin/sh
# Build and sign the wazuh-agent .apk in a container.
#   KEY_DIR  directory holding the abuild signing key pair (*.rsa + *.rsa.pub); created if empty
#   OUT_DIR  where the package repository is written (default ./out)
set -eu
here=$(cd "$(dirname "$0")" && pwd)
KEY_DIR=${KEY_DIR:-$HOME/.abuild-wazuh-agent}
OUT_DIR=${OUT_DIR:-$here/../out}
PACKAGER=${PACKAGER:-"auguruk <auguruk@users.noreply.github.com>"}
mkdir -p "$KEY_DIR" "$OUT_DIR"; chmod 700 "$KEY_DIR"

docker build -t wazuh-agent-apk-builder -f "$here/Dockerfile.builder" "$here"

if ! ls "$KEY_DIR"/*.rsa >/dev/null 2>&1; then
	echo "Generating signing key in $KEY_DIR"
	docker run --rm -e PACKAGER="$PACKAGER" -v "$KEY_DIR":/keys wazuh-agent-apk-builder \
		sh -c 'abuild-keygen -n && cp /root/.abuild/*.rsa /root/.abuild/*.rsa.pub /keys/ \
			&& chmod 600 /keys/*.rsa && chmod 644 /keys/*.rsa.pub && chown '"$(id -u):$(id -g)"' /keys/*' 
fi

docker run --rm -e PACKAGER="$PACKAGER" -v "$here":/src:ro -v "$KEY_DIR":/keys:ro -v "$OUT_DIR":/out \
	wazuh-agent-apk-builder sh -euc '
		mkdir -p /build/wazuh/wazuh-agent && cd /build/wazuh/wazuh-agent
		cp /src/APKBUILD /src/wazuh-agent.* /src/wazuh-agent-setup /src/musl_compat.h .
		key=$(ls /keys/*.rsa | head -1)
		cp "$key.pub" /etc/apk/keys/
		export PACKAGER_PRIVKEY="$key"
		abuild -F checksum
		abuild -F -P /out
		cp "$key.pub" /out/
		chown -R '"$(id -u):$(id -g)"' /out'
echo "Packages:"; find "$OUT_DIR" -name "*.apk" -o -name "*.rsa.pub"
