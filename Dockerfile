ARG ALPINE_IMAGE=alpine:3.25@sha256:deacde40308b959536d03736c06b3d40e090189155a25fe244ec5c606cf9dc2e

FROM ${ALPINE_IMAGE} AS unrar
# renovate: datasource=custom.unrar depName=unrar
ARG UNRAR_VERSION=7.3.3
ADD https://www.rarlab.com/rar/unrarsrc-${UNRAR_VERSION}.tar.gz /tmp/unrar.tar.gz
RUN apk add --no-cache build-base && \
    tar -xzf /tmp/unrar.tar.gz -C /tmp && \
    make -C /tmp/unrar -f makefile LDFLAGS="-pthread -static"

FROM ${ALPINE_IMAGE}

# s6-overlay: a failed start script stops the container, a start has no time limit, a service in /etc/services.d gets 180 s to stop.
ENV APP_DIR="/app" CONFIG_DIR="/config" \
    XDG_CONFIG_HOME="/config/.config" XDG_CACHE_HOME="/config/.cache" XDG_DATA_HOME="/config/.local/share" \
    PUID="1000" PGID="1000" UMASK="002" TZ="Etc/UTC" \
    LANG="en_US.UTF-8" LANGUAGE="en_US:en" LC_ALL="en_US.UTF-8" \
    S6_BEHAVIOUR_IF_STAGE2_FAILS="2" S6_CMD_WAIT_FOR_SERVICES_MAXTIME="0" S6_SERVICES_GRACETIME="180000"

# Keep this before the packages: with no C++ library in the image yet, only a static unrar can run.
COPY --from=unrar /tmp/unrar/unrar /usr/bin/unrar
RUN unrar > /dev/null

# A new BUILD_DATE changes this command, so the packages are installed again, not taken from a cached layer.
ARG BUILD_DATE
RUN echo "packages as of ${BUILD_DATE}" && \
    apk upgrade --no-cache --available && \
    apk add --no-cache \
        bash ca-certificates coreutils curl findutils grep jq p7zip python3 sed shadow tzdata unzip wget

ARG TARGETARCH
# renovate: datasource=github-releases depName=just-containers/s6-overlay versioning=loose extractVersion=^v(?<version>.+)$
ARG S6_OVERLAY_VERSION=3.2.3.2
RUN set -eu; \
    case "${TARGETARCH}" in \
        amd64) arch="x86_64" ;; \
        arm64) arch="aarch64" ;; \
        *) echo "no s6-overlay build for ${TARGETARCH}" >&2; exit 1 ;; \
    esac; \
    url="https://github.com/just-containers/s6-overlay/releases/download/v${S6_OVERLAY_VERSION}"; \
    mkdir /tmp/s6; \
    cd /tmp/s6; \
    for part in noarch "${arch}" symlinks-noarch symlinks-arch; do \
        curl -fsSL --retry 3 -O "${url}/s6-overlay-${part}.tar.xz"; \
        curl -fsSL --retry 3 -O "${url}/s6-overlay-${part}.tar.xz.sha256"; \
        sha256sum -c "s6-overlay-${part}.tar.xz.sha256"; \
        tar -C / -Jxpf "s6-overlay-${part}.tar.xz"; \
    done; \
    cd /; \
    rm -r /tmp/s6

# /config stays root-owned in the image: init-setup gives it to PUID:PGID when a container starts.
RUN mkdir "${APP_DIR}" "${CONFIG_DIR}" && \
    useradd --uid 1000 --user-group --groups users --home-dir "${CONFIG_DIR}" --shell /bin/false app

COPY root/ /

VOLUME ["${CONFIG_DIR}"]

ENTRYPOINT ["/init"]
