#!/usr/bin/env bash
# shellcheck disable=SC2016  # the quoted shell text runs inside the container

# What an image built on this base relies on, checked by starting a built image.
# Usage: tests/contract.sh <image>   (ACCOUNT=<name> when the image's account has another name)

set -euo pipefail

image="${1:?usage: tests/contract.sh <image>}"
account="${ACCOUNT:-app}"
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
tag="contract-$$"
failed=0
unset PUID PGID UMASK TZ # "-e NAME" then takes NAME out of the container's environment

cleanup() {
    docker rm -f -v "${tag}" > /dev/null 2>&1 || true
    docker volume rm -f "${tag}-config" "${tag}-secrets" > /dev/null 2>&1 || true
    docker image rm -f "${tag}" > /dev/null 2>&1 || true
}
trap cleanup EXIT

check() {
    if [[ "$2" == "$3" ]]; then
        echo "ok    $1"
        return
    fi
    failed=1
    echo "FAIL  $1"
    echo "  expected: ${2//$'\n'/ | }"
    echo "  got:      ${3//$'\n'/ | }"
}

# probe [docker run options] <shell text>: starts the image, runs the text as root after the
# start scripts, and prints what the text wrote after "=> ".
probe() {
    docker run --rm -e "ACCOUNT=${account}" "${@:1:$#-1}" "${image}" with-contenv bash -c "${!#}" 2>&1 |
        sed -n 's/^=> //p'
}

# refuses <label> <words> [docker run options]: the start must stop the container and log the words.
# The log must not hold "hunter2", the value that stands for a secret.
refuses() {
    local label="$1" words="$2" log status=0
    shift 2
    log="$(docker run --rm "$@" "${image}" with-contenv bash -c 'echo "=> started"' 2>&1)" || status=$?
    if [[ "${status}" -ne 0 && "${log}" != *"=> started"* && "${log}" == *"${words}"* && "${log}" != *hunter2* ]]; then
        echo "ok    ${label}"
        return
    fi
    failed=1
    echo "FAIL  ${label}: exit ${status}, wanted a stop with [${words}] in the log"
    grep -v '^s6-rc: info' <<< "${log}" | tail -n 5 | sed 's/^/  /'
}

# report: what the app's service wrote into /config, then the owner and mode of that file.
report() {
    for _ in $(seq 1 60); do
        if docker exec "${tag}" test -s /config/report 2> /dev/null; then
            docker exec "${tag}" sh -c 'cat /config/report; stat -c "%u:%g %a" /config/report'
            return
        fi
        sleep 1
    done
    docker logs "${tag}" 2>&1 | tail -n 5
}

# seed: usermod -u walks a home that the old id owns, so /config and "old" get id 1000 before each id case.
seed() {
    docker run --rm --entrypoint sh -v "${tag}-config:/config" -v "${tag}-secrets:/secrets" "${image}" -c '
        touch /config/old /config/other && chown 1000:1000 /config /config/old && chown 1234:1234 /config/other &&
        printf "s3cret\n" > /secrets/api_key && printf "two\n" > /secrets/second && : > /secrets/empty'
}

check "the defaults" "$(printf '%s\n' \
    "account 1000:1000:/config:/bin/false" \
    "groups 100 1000" \
    "config 1000:1000 755" \
    "env 1000 1000 002 Etc/UTC /app /config /config/.config /config/.cache /config/.local/share" \
    "locale en_US.UTF-8 en_US:en en_US.UTF-8" \
    "s6 2 0 180000")" \
    "$(probe '
        echo "=> account $(getent passwd "$ACCOUNT" | cut -d: -f3,4,6,7)"
        echo "=> groups $(s6-setuidgid "$ACCOUNT" id -G | tr " " "\n" | sort -n | paste -sd" " -)"
        echo "=> config $(stat -c "%u:%g %a" /config)"
        echo "=> env $PUID $PGID $UMASK $TZ $APP_DIR $CONFIG_DIR $XDG_CONFIG_HOME $XDG_CACHE_HOME $XDG_DATA_HOME"
        echo "=> locale $LANG $LANGUAGE $LC_ALL"
        echo "=> s6 $S6_BEHAVIOUR_IF_STAGE2_FAILS $S6_CMD_WAIT_FOR_SERVICES_MAXTIME $S6_SERVICES_GRACETIME"
        for tool in bash curl jq python3 unrar 7z unzip wget; do
            command -v "$tool" > /dev/null || echo "=> no $tool"
        done')"

owners='
    echo "=> account $(getent passwd "$ACCOUNT" | cut -d: -f3,4)"
    echo "=> process $(s6-setuidgid "$ACCOUNT" sh -c "id -u; id -g; id -G" | paste -sd" " -)"
    echo "=> config $(stat -c %u:%g /config)"
    echo "=> old $(stat -c %u:%g /config/old)"
    echo "=> other $(stat -c %u:%g /config/other)"'
seed
check "PUID=99 PGID=100: the ids change, and only /config itself changes owner" \
    "$(printf '%s\n' "account 99:100" "process 99 100 100" "config 99:100" "old 1000:1000" "other 1234:1234")" \
    "$(probe -e PUID=99 -e PGID=100 -v "${tag}-config:/config" "${owners}")"
seed
check "PUID=0 PGID=0: the ids change, and only /config itself changes owner" \
    "$(printf '%s\n' "account 0:0" "process 0 0 0 100" "config 0:0" "old 1000:1000" "other 1234:1234")" \
    "$(probe -e PUID=0 -e PGID=0 -v "${tag}-config:/config" "${owners}")"
check "PUID=010 PGID=0100: a leading zero does not make the number octal" "10:100" \
    "$(probe -e PUID=010 -e PGID=0100 'echo "=> $(getent passwd "$ACCOUNT" | cut -d: -f3,4)"')"
check "TZ not set: the start goes on, in UTC" "+0000" "$(probe -e TZ 'echo "=> $(date +%z)"')"
check "an unreadable IMAGE_STATS does not stop the start" "started" "$(probe -e IMAGE_STATS=%%% 'echo "=> started"')"

check "PUID is also the id of another account: the account joins the group of each device node" "27 100 1000 4242" \
    "$(docker run --rm --entrypoint sh -e "ACCOUNT=${account}" -e PUID=4343 "${image}" -c '
        sed -i "1i twin:x:4343:4242::/:/sbin/nologin" /etc/passwd &&
        mkdir -p /dev/dri && mknod /dev/dri/card0 c 226 0 && mknod /dev/dri/renderD128 c 226 128 &&
        chgrp 27 /dev/dri/card0 && chgrp 4242 /dev/dri/renderD128 && exec /init with-contenv bash -c "$1"' \
        sh 'echo "=> $(s6-setuidgid "$ACCOUNT" id -G | tr " " "\n" | sort -n | paste -sd" " -)"' 2>&1 | sed -n 's/^=> //p')"

check "each FILE__ variable gives its variable the content of its file" "[s3cret] [two]" "$(probe \
    -e FILE__API_KEY=/run/secrets/api_key -e FILE__SECOND=/run/secrets/second -v "${tag}-secrets:/run/secrets:ro" \
    'echo "=> [$API_KEY] [$SECOND]"')"
refuses "a secret file that is empty" "the file [/run/secrets/empty] is empty" \
    -e FILE__API_KEY=/run/secrets/empty -v "${tag}-secrets:/run/secrets:ro"
refuses "a FILE__ value that is no file stays out of the log" "FILE__API_KEY does not name a file" -e FILE__API_KEY=hunter2
refuses "a PUID that is not set" "PUID must be a number" -e PUID
refuses "a PUID above the largest id" "PUID must be a number" -e PUID=4294967296
refuses "a PUID so large that it wraps around to 0" "PUID must be a number" -e PUID=18446744073709551616
refuses "a UMASK that is not set" "UMASK must be a mode" -e UMASK
refuses "a PGID that is not a number" "PGID must be a number" -e PGID=-1
refuses "a UMASK that is not a mode" "UMASK must be a mode" -e UMASK=9z
refuses "VPN_ENABLED=true: there is no VPN to start" "VPN_ENABLED is [true], but this image has no VPN" -e VPN_ENABLED=true
check "VPN_ENABLED=false: the start goes on" "started" "$(probe -e VPN_ENABLED=false 'echo "=> started"')"

docker build -q -t "${tag}" --build-arg "BASE=${image}" --build-arg "ACCOUNT=${account}" "${here}/app" > /dev/null
docker run -d --name "${tag}" -e PUID=99 -e PGID=100 -e UMASK=027 -e TZ=Australia/Perth \
    -e FILE__API_KEY=/run/secrets/api_key -v "${tag}-secrets:/run/secrets:ro" "${tag}" > /dev/null
service="$(printf '%s\n' "99 100 100 s3cret +0800" "99:100 640")"
check "an app image: its service has the ids, the secret, the time zone and UMASK" "${service}" "$(report)"
check "an app image: the start log names its image, revision and version" "example/probe abc1234 1.2.3" \
    "$(docker logs "${tag}" 2>&1 | sed -n -E 's/^(Image|Revision|Version): +//p' | paste -sd' ' -)"
check "an app image: a line from log_inf has the time and the level" "1" \
    "$(docker logs "${tag}" 2>&1 | grep -c -E '^\[[0-9]{4}(-[0-9]{2}){2} [0-9]{2}(:[0-9]{2}){2}\] \[INF\] The probe starts\.$')"
docker exec "${tag}" rm /config/report
docker restart "${tag}" > /dev/null
check "an app image: the same after a restart" "${service}" "$(report)"

if [[ "${failed}" -ne 0 ]]; then
    echo "The contract does not hold for ${image}."
    exit 1
fi
echo "The contract holds for ${image}."
