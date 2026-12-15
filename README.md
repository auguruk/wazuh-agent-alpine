# wazuh-agent-alpine

A small [Wazuh](https://wazuh.com) agent container image on **Alpine Linux**. It is built from the official Wazuh source.

Wazuh stopped publishing Alpine (`.apk`) agent packages after **4.8.2**. Their official
[Linux agent install guide](https://documentation.wazuh.com/current/installation-guide/wazuh-agent/wazuh-agent-package-linux.html)
now covers only APT, Yum, DNF and ZYpp. This image follows the same steps on Alpine/musl:

1. Compile the agent from the tagged Wazuh release, using the same `make deps` / `make TARGET=agent` / `install.sh` steps as Wazuh's own Alpine package recipe.
2. Install it to `/var/ossec`.
3. Set the manager address and enrolment details at start-up from the same `WAZUH_*` variables the guide uses.

It is a **drop-in replacement for `wazuh/wazuh-agent`**: same environment variables, same `/wazuh-config-mount` behaviour, same `/entrypoint-scripts` hook.
It is much smaller than the official Amazon Linux based image.

> Unofficial community image. Not affiliated with or endorsed by Wazuh, Inc.

## Native Alpine package (.apk)

The same build is also packaged as a signed native `.apk` for Alpine hosts without Docker. It is in
[Releases](https://github.com/auguruk/wazuh-agent-alpine/releases) and has been tested on Alpine 3.22, x86_64.

```sh
# 1. Trust the package signing key
wget -O /etc/apk/keys/auguruk@users.noreply.github.com-6b20c00e.rsa.pub \
  https://raw.githubusercontent.com/auguruk/wazuh-agent-alpine/main/keys/auguruk@users.noreply.github.com-6b20c00e.rsa.pub

# 2. Install
wget https://github.com/auguruk/wazuh-agent-alpine/releases/download/apk-4.14.11-r1/wazuh-agent-4.14.11-r1.apk
apk add ./wazuh-agent-4.14.11-r1.apk

# 3. Point it at your manager, then start it now and at boot
wazuh-agent-setup --manager wazuh.example.com --name "$(hostname)" --password 'your-enrolment-password'
rc-update add wazuh-agent default
rc-service wazuh-agent start
```

`wazuh-agent-setup --help` lists all options: event port, group, separate enrolment server/port and password file.
The `WAZUH_MANAGER=... apk add` form from Wazuh's docs does not work, because apk does not pass environment variables to package scripts.

- **Upgrades** (`apk add ./wazuh-agent-<newer>.apk`) keep `ossec.conf`, `client.keys`, `authd.pass`,
  `local_internal_options.conf` and `etc/shared`. If the agent was running, it is stopped and restarted.
- **Removal** (`apk del wazuh-agent`) stops the agent and removes the `wazuh` user. The config, agent key and logs are
  left in `/var/ossec`. Delete that folder to wipe the agent completely.
- Build it yourself: `apk/build.sh`. It builds in a container and signs with a key from `~/.abuild-wazuh-agent`,
  which it creates if missing.

## Quick start (container)

```sh
docker run -d --name wazuh-agent --hostname "$(hostname)" \
  -e WAZUH_MANAGER_SERVER=wazuh.example.com \
  -e WAZUH_AGENT_NAME="$(hostname)" \
  -e WAZUH_REGISTRATION_PASSWORD='your-enrolment-password' \
  -v wazuh_agent_etc:/var/ossec/etc \
  -v /:/host:ro \
  majjudd/wazuh-agent-alpine:4.14.11
```

See [`docker-compose.example.yml`](docker-compose.example.yml) for Compose.

Keep `/var/ossec/etc` on a volume. It holds `client.keys`, so the agent keeps its identity when the container is re-created instead of enrolling again.

## Environment variables

| Variable | Default | Meaning |
|---|---|---|
| `WAZUH_MANAGER_SERVER` | *(required)* | Manager address the agent reports to |
| `WAZUH_MANAGER_PORT` | `1514` | Manager event port |
| `WAZUH_REGISTRATION_SERVER` | `$WAZUH_MANAGER_SERVER` | Enrolment (authd) address |
| `WAZUH_REGISTRATION_PORT` | `1515` | Enrolment port |
| `WAZUH_REGISTRATION_PASSWORD` | *(none)* | Enrolment password, written to `etc/authd.pass` (mode 640) |
| `WAZUH_AGENT_NAME` | `wazuh-agent-<hostname>` | Agent name shown in the dashboard |
| `WAZUH_AGENT_GROUP` | `default` | Agent group(s), comma-separated |

The variables fill in the `CHANGE_*` placeholders in `ossec.conf`. If you mount your own config, keep those placeholders to use the variables, or write the values directly.

## Custom configuration

Anything mounted under `/wazuh-config-mount` is copied over `/var/ossec` at start-up:

```yaml
volumes:
  - ./ossec.conf:/wazuh-config-mount/etc/ossec.conf:ro
```

The default config is [`config/ossec.conf`](config/ossec.conf). It is Wazuh's container agent config with the Alpine SCA profile, and it skips Docker's overlay directories in rootcheck.

Shell scripts in `/entrypoint-scripts/*.sh` run in order before the agent starts.

## Building

```sh
docker build -t wazuh-agent-alpine .
# a different Wazuh release or Alpine base:
docker build --build-arg WAZUH_VERSION=4.14.11 --build-arg ALPINE_VERSION=3.22 -t wazuh-agent-alpine .
```

The build is multi-stage: a full toolchain compiles the agent, and only `/var/ossec` and its runtime libraries go into the final image.

Image tags follow the Wazuh version (`4.14.11`, `latest`). Keep the agent version at or below your manager's version.

## What is changed for Alpine (musl)

The Wazuh source is built unmodified, except for these build-time adjustments (see the [Dockerfile](Dockerfile)):

| Area | Change | Why |
|---|---|---|
| eBPF FIM helper (`libbpf-bootstrap`) | Built first, serially, with `clang -g`. Only the BPF object and skeleton are built. | It git-clones its own sources (parallel jobs race), its BPF code needs clang, and the upstream x86 `libmodern.so` target cannot compile. |
| Bundled `rpm` library | Defines `GLOB_BRACE`/`GLOB_ONLYDIR` as 0 | musl's `glob()` lacks these GNU flags |
| Inventory (`data_provider`) | [`musl/musl_compat.h`](musl/musl_compat.h) supplies `getpwent_r`, `fgetpwent_r`, `getgrent_r`, `fgetgrent_r`, `pread64`/`off64_t`, `_PATH_UTMPX` | glibc-only interfaces |
| Berkeley DB | Built explicitly before the agent | Upstream links prebuilt glibc copies; from source it is not a make dependency |

Tested: the agent enrols with a 4.14.11 manager, connects, and runs FIM, rootcheck, SCA, syscollector and logcollector.

## Notes

- **File integrity monitoring and log collection of the host** need host paths mounted, e.g. `/:/host:ro`. Then point `<syscheck>` / `<localfile>` entries at `/host/...`.
- **Active response** runs inside the container, so firewall-drop style responses will not affect the host unless you grant extra privileges. That is not done by default.
- Architectures: `linux/amd64`. Other architectures can be built locally with `docker buildx`.

## Licence

GPL-2.0, the same as Wazuh. See [LICENSE](LICENSE). Wazuh is a trademark of Wazuh, Inc.
