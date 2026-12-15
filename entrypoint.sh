#!/bin/sh
# Wazuh agent container entrypoint (Alpine). Same environment variables and config-mount
# behaviour as the official wazuh/wazuh-agent image, so it can be used as a drop-in.
set -eu

WAZUH_INSTALL_PATH=/var/ossec
WAZUH_CONFIG_MOUNT=/wazuh-config-mount
: "${WAZUH_MANAGER_SERVER:?WAZUH_MANAGER_SERVER must be set to the manager address}"
WAZUH_MANAGER_PORT=${WAZUH_MANAGER_PORT:-1514}
WAZUH_REGISTRATION_SERVER=${WAZUH_REGISTRATION_SERVER:-$WAZUH_MANAGER_SERVER}
WAZUH_REGISTRATION_PORT=${WAZUH_REGISTRATION_PORT:-1515}
WAZUH_AGENT_NAME=${WAZUH_AGENT_NAME:-wazuh-agent-$(hostname)}
WAZUH_AGENT_GROUP=${WAZUH_AGENT_GROUP:-default}
CONF=$WAZUH_INSTALL_PATH/etc/ossec.conf

log() { echo "[entrypoint] $*"; }

# 1. Copy mounted files over the installation (e.g. /wazuh-config-mount/etc/ossec.conf).
if [ -d "$WAZUH_CONFIG_MOUNT" ] && [ -n "$(ls -A "$WAZUH_CONFIG_MOUNT" 2>/dev/null)" ]; then
  log "copying files from $WAZUH_CONFIG_MOUNT"
  cp -rv "$WAZUH_CONFIG_MOUNT"/. "$WAZUH_INSTALL_PATH"/
fi

# 2. Fill in manager / enrollment placeholders.
esc() { printf '%s' "$1" | sed -e 's/[\/&#]/\\&/g'; }
sed -i \
  -e "s#<address>CHANGE_MANAGER_IP</address>#<address>$(esc "$WAZUH_MANAGER_SERVER")</address>#g" \
  -e "s#<port>CHANGE_MANAGER_PORT</port>#<port>$(esc "$WAZUH_MANAGER_PORT")</port>#g" \
  -e "s#<manager_address>CHANGE_ENROLL_IP</manager_address>#<manager_address>$(esc "$WAZUH_REGISTRATION_SERVER")</manager_address>#g" \
  -e "s#<port>CHANGE_ENROLL_PORT</port>#<port>$(esc "$WAZUH_REGISTRATION_PORT")</port>#g" \
  -e "s#<agent_name>CHANGE_AGENT_NAME</agent_name>#<agent_name>$(esc "$WAZUH_AGENT_NAME")</agent_name>#g" \
  -e "s#<groups>CHANGE_AGENT_GROUP</groups>#<groups>$(esc "$WAZUH_AGENT_GROUP")</groups>#g" \
  "$CONF"

if [ -n "${WAZUH_REGISTRATION_PASSWORD:-}" ]; then
  umask 027
  printf '%s\n' "$WAZUH_REGISTRATION_PASSWORD" > "$WAZUH_INSTALL_PATH/etc/authd.pass"
  chown root:wazuh "$WAZUH_INSTALL_PATH/etc/authd.pass"
  chmod 640 "$WAZUH_INSTALL_PATH/etc/authd.pass"
fi
chown root:wazuh "$CONF"; chmod 660 "$CONF"

# 3. Optional user hooks, run in order.
if [ -d /entrypoint-scripts ]; then
  for s in $(ls /entrypoint-scripts/*.sh 2>/dev/null | sort -n); do log "running $s"; sh "$s"; done
fi

# 4. Start the agent; stop it cleanly on SIGTERM/SIGINT.
stop() { log "stopping wazuh agent"; "$WAZUH_INSTALL_PATH/bin/wazuh-control" stop || true; exit 0; }
trap stop TERM INT

mkdir -p "$WAZUH_INSTALL_PATH/logs"; touch "$WAZUH_INSTALL_PATH/logs/ossec.log"
chown wazuh:wazuh "$WAZUH_INSTALL_PATH/logs/ossec.log"
log "starting Wazuh agent ${WAZUH_VERSION:-} -> manager $WAZUH_MANAGER_SERVER:$WAZUH_MANAGER_PORT as '$WAZUH_AGENT_NAME'"
"$WAZUH_INSTALL_PATH/bin/wazuh-control" start

# Stream the agent log to the container log; wait so the trap can run.
tail -n 0 -F "$WAZUH_INSTALL_PATH/logs/ossec.log" &
wait $!
