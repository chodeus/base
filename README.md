# base

The base image that my other container images start from: Alpine, s6-overlay and the start scripts that they share.

## Tags

`ghcr.io/chodeus/base`, for `linux/amd64` and `linux/arm64`.

| Tag | What it is |
| --- | --- |
| `latest` | The newest build of the `main` branch that passed its checks; the tag `main` names it too. Each merge to `main` starts a run of the build workflow, and so does a daily check that finds an update for one of its system packages. A run that passes publishes its image. |
| `sha-<short commit id>` | The newest build of that commit. |

There are no releases. An image built on this one pins `latest` by digest:

```dockerfile
FROM ghcr.io/chodeus/base:latest@sha256:<digest>
```

## What an image built on it gets

- **s6-overlay** as the entrypoint (`/init`). A start script that fails stops the container.
- **The account `app`** (id 1000, home `/config`). At each start it takes the ids in `PUID` and `PGID` and joins the groups of the devices in `/dev/dri` and `/dev/dvb`. `/config` itself is given to those ids; the files in it are left as they are.
- **Settings:** `PUID` (default `1000`), `PGID` (`1000`), `UMASK` (`002`) and `TZ` (`Etc/UTC`). A `PUID`, `PGID` or `UMASK` that is not valid stops the start with a message that names it.
- **No VPN:** the image has none. `VPN_ENABLED=true` stops the start with a message, because the app would run with no tunnel.
- **Secrets from files:** `FILE__NAME=/path/to/file` gives the services `NAME`. Its value is the contents of that file without the newlines at its end. A file that is missing, empty or only newlines stops the start.
- **Folders:** `/app` for the application and `/config` (a volume) for its data. `XDG_CONFIG_HOME`, `XDG_CACHE_HOME` and `XDG_DATA_HOME` point into `/config`.
- **Tools:** `bash`, `coreutils`, `curl`, `findutils`, `grep`, `jq`, `p7zip`, `python3`, `sed`, `shadow`, `tzdata`, `unrar`, `unzip`, `wget` and the CA certificates.
- **Log lines** for start scripts: `log_inf`, `log_wrn` and `log_err`, from `/etc/s6-overlay/scripts/bash-functions`.

## A service on this base

[`tests/app`](tests/app) is a complete example. A service named `service-myapp` is four files:

| File under `/etc/s6-overlay/` | Contents |
| --- | --- |
| `s6-rc.d/service-myapp/type` | `longrun` |
| `s6-rc.d/service-myapp/dependencies.d/init-setup` | empty: the service starts after the account is set up |
| `s6-rc.d/service-myapp/run` | the script below, executable |
| `user-bundles.d/user/contents.d/service-myapp` | empty: the service starts with the container |

```bash
#!/command/with-contenv bash
source /etc/s6-overlay/scripts/bash-functions

umask "${UMASK}"
log_inf "My app starts."
exec s6-setuidgid app /app/myapp
```

## Tests

`tests/contract.sh <image>` starts a built image and checks what an image built on this one relies on. The build workflow builds the image for each platform, scans it, then runs the check on that same build. The image that it pushes is that build: nothing is built a second time.
