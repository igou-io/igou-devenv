#!/usr/bin/env bash
# Boot the image the way the devcontainer CLI does and check that systemd, T3
# Code and T3's agent isolation work. Runs outside the image, against Docker:
#   tests/test-systemd.sh <image>
# TEST_SYSTEMD_UNPRIVILEGED=1 drops --privileged and the host's /dev, for a
# trial on a machine whose devices must stay out of reach.
set -euo pipefail

IMAGE="${1:?usage: test-systemd.sh <image>}"
REPO="$(cd "$(dirname "$0")/.." && pwd)"
NAME="devenv-test-systemd-$$"
FAILURES=0

check() {
    local name="$1"
    shift
    if "$@"; then
        echo "  [OK] $name"
    else
        echo "  [FAIL] $name"
        FAILURES=$((FAILURES + 1))
    fi
}
root() { docker exec -u root "$NAME" bash -c "$1"; }
user() { docker exec -u igou -e HOME=/home/igou -e XDG_RUNTIME_DIR=/run/user/1000 "$NAME" bash -c "$1"; }
weights() {
    root 'cd /sys/fs/cgroup/user.slice/user-1000.slice/user@1000.service/app.slice && cat t3code.service/cpu.weight app-t3code.slice/cpu.weight | xargs' || true
}
start_devcontainer_hooks() {
    docker exec -u igou -e HOME=/home/igou -e BASH_ENV=/home/igou/.bashrc \
        -e SSH_AUTH_SOCK=/tmp/ssh-agent.sock "$NAME" \
        bash -c '/workspace/igou-devenv/.devcontainer/post-start.sh'
}
cleanup() { docker rm -f -v "$NAME" >/dev/null 2>&1 || true; }
trap cleanup EXIT

mode=(--privileged --device=/dev/fuse --device=/dev/net/tun -v /dev:/dev)
if [ -n "${TEST_SYSTEMD_UNPRIVILEGED:-}" ]; then
    mode=(--security-opt writable-cgroups=true)
fi
mapfile -t run_args < <(jq -r '.runArgs[]
    | select(test("^--(tmpfs|cgroupns|stop-signal)="))' "$REPO/.devcontainer/devcontainer.json")
entrypoint=$(docker image inspect "$IMAGE" \
    --format '{{ index .Config.Labels "devcontainer.metadata" }}' | jq -r '.[].entrypoint // empty' 2>/dev/null || true)

# The same shell wrapper the devcontainer CLI uses as the container's command.
docker create --name "$NAME" "${mode[@]}" "${run_args[@]}" \
    -v /var/run/docker.sock:/var/run/docker.sock \
    --entrypoint /bin/sh "$IMAGE" -c "echo Container started
trap \"exit 0\" 15
$entrypoint
exec \"\$@\"
while sleep 1 & wait \$!; do :; done" - >/dev/null
tar -C "$REPO" --owner=1000 --group=1000 --exclude=.git --transform='s,^\.,igou-devenv,' -c . \
    | docker cp -q - "$NAME:/workspace"
docker start "$NAME" >/dev/null
sleep 3

check "systemd is PID 1" [ "$(root 'cat /proc/1/comm')" = systemd ]
if [ "$FAILURES" -gt 0 ]; then
    echo "==> systemd did not start; skipping the remaining checks"
    exit 1
fi
user 'mkdir -p ~/.t3 && cp /workspace/igou-devenv/dotfiles/.bashrc ~/.bashrc && mkdir -p ~/.bashrc.d && cp /workspace/igou-devenv/dotfiles/.bashrc.d/*.sh ~/.bashrc.d/'
start_devcontainer_hooks

check "system reached running state" [ "$(root 'systemctl is-system-running --wait')" = running ]
check "T3 Code answers" user 'curl -fsS -m 5 --retry 20 --retry-delay 1 --retry-connrefused -o /dev/null http://127.0.0.1:3773/'
check "T3 Code runs as the user service" [ "$(user 'systemctl --user is-active t3code.service')" = active ]
check "agent scopes are on" user 'grep -q "Agent scopes are on" ~/.t3/serve.log'
weights=$(weights)
check "server and agents have CPU weights 1000 and 10 (got: $weights)" [ "$weights" = "1000 10" ]

# Anything else running could act on the host through /dev.
unexpected=$(root 'systemctl list-units --type=service --state=active,activating --no-legend --plain' | awk '{print $1}' \
    | grep -vE '^(dbus-broker|devenv-docker-group|systemd-(hostnamed|journald|logind|machined|tmpfiles-setup|user-sessions|userdb-load-credentials|userdbd)|user-runtime-dir@1000|user@1000|virt(qemu|network|storage|log|lock)d)\.service$' || true)
check "only listed services run (unexpected: ${unexpected:-none})" [ -z "$unexpected" ]
timers=$(root 'systemctl list-units --type=timer --state=active --no-legend --plain' | awk '{print $1}')
check "no system timers run (got: ${timers:-none})" [ -z "$timers" ]

update_output=$(user 'timeout 60 t3 update --yes 2>&1' || true)
check "T3 Code refuses to update itself" grep -q 'manages T3 Code updates' <<<"$update_output"

# shellcheck disable=SC2016 # expands inside the container
environment=$(user 'tr "\0" "\n" < /proc/$(systemctl --user show -P MainPID t3code.service)/environ')
for expected in BASH_ENV=/home/igou/.bashrc SSH_AUTH_SOCK=/tmp/ssh-agent.sock DISABLE_AUTOUPDATER=1 MISE_DATA_DIR=/opt/mise; do
    check "T3 Code has $expected" grep -qxF "$expected" <<<"$environment"
done
check "T3 Code finds user binaries" grep -qE '^PATH=.*/home/igou/\.local/bin' <<<"$environment"
socket_gid=$(root 'stat -c %g /var/run/docker.sock')
check "T3 Code can use the Docker socket" \
    user "grep -E '^Groups:.*\\b$socket_gid\\b' /proc/\$(systemctl --user show -P MainPID t3code.service)/status >/dev/null"
check "libvirt answers" user 'virsh -c qemu:///system version >/dev/null'
if [ -z "${TEST_SYSTEMD_UNPRIVILEGED:-}" ]; then
    check "nested Podman works beside the user manager" user 'cd /workspace/igou-devenv && tests/test-podman.sh'
fi

user 'touch /tmp/keep-me'
docker restart "$NAME" >/dev/null
# Commands that arrive while systemd starts must not cost T3 its priority.
for _ in 1 2 3 4 5 6; do docker exec -d "$NAME" sleep 60; done
sleep 3
start_devcontainer_hooks
check "/tmp survives a restart" user 'test -e /tmp/keep-me'
check "T3 Code answers after a restart" user 'curl -fsS -m 5 --retry 20 --retry-delay 1 --retry-connrefused -o /dev/null http://127.0.0.1:3773/'
weights=$(weights)
check "CPU weights survive a busy restart (got: $weights)" [ "$weights" = "1000 10" ]
stop_started=$SECONDS
docker stop "$NAME" >/dev/null
check "the container stops cleanly ($((SECONDS - stop_started))s)" [ $((SECONDS - stop_started)) -lt 10 ]

echo "==> $FAILURES failure(s)"
[ "$FAILURES" -eq 0 ]
