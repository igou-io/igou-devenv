#!/usr/bin/env bash
# Runs every time the container starts (not just on creation).
set -euo pipefail

if [ -n "${CI:-}" ]; then
    echo "==> CI detected, skipping post-start checks"
    exit 0
fi

# Poll until a background service is listening on its port (up to 15s).
# The long-lived t3 service is forked near the end of this
# script; when it runs as a devcontainer-CLI postStart exec, the exec
# session is torn down as soon as the script exits and can reap a child
# that is still mid-startup. Waiting for the listen socket keeps the
# script alive past that window and makes a failed start loud instead of
# silent. Non-fatal: a WARN never blocks the rest of post-start.
wait_for_listen() {
    port=$1 svc=$2 log=$3
    for _ in $(seq 1 30); do
        if ss -ltnH 2>/dev/null | awk '{print $4}' | grep -qE "[:.]${port}\$"; then
            echo "    ${svc} listening on :${port}"
            return 0
        fi
        sleep 0.5
    done
    echo "    WARNING (non-fatal): ${svc} not listening on :${port} after 15s (see ${log})"
    return 0
}

# ---------------------------------------------------------------------------
# Container-local SSH agent (igou-docs/devenv/Devenv Environment and Credential Decisions.md)
# No host agent forwarding: a dedicated agent listens on the fixed socket
# path devcontainer.json exports as SSH_AUTH_SOCK. It starts empty — load
# keys on demand from 1Password with ssh-use (dotfiles/.bashrc).
# Non-fatal: agent bootstrap must not block the rest of post-start.
# ---------------------------------------------------------------------------
echo "==> Ensuring container-local SSH agent..."
/workspace/igou-devenv/bin/ensure-ssh-agent 2>&1 | sed 's/^/    /' \
    || echo "    WARNING (non-fatal): SSH agent setup failed"


# ---------------------------------------------------------------------------
# Writable-layer hygiene (igou-devenv#187): nested podman images, stale
# scratchpads, old CLI versions, package caches. Non-fatal.
# ---------------------------------------------------------------------------
echo "==> Pruning container writable layer..."
/workspace/igou-devenv/.devcontainer/hygiene.sh 2>&1 \
    || echo "    WARNING (non-fatal): hygiene pass failed"

# ---------------------------------------------------------------------------
# Docker socket permissions — reuse the group owning the socket's GID so
# the non-root user can access it without socat proxying. A no-op under
# systemd, where devenv-docker-group.service already ran at boot.
# ---------------------------------------------------------------------------
sudo /usr/local/bin/devenv-docker-group "$(id -un)"

# The full devcontainer boots systemd (see rootfs/usr/local/bin/devenv-init),
# which owns D-Bus and socket-activates libvirt. CI's test container and a
# locally built image (`make up`) have no systemd and use the manual starts.
if [ -d /run/systemd/system ]; then
    HAVE_SYSTEMD=1
else
    HAVE_SYSTEMD=
fi

# ---------------------------------------------------------------------------
# Start the D-Bus system bus. libvirt's URI resolver (`qemu:///system`)
# uses D-Bus to discover the modular daemon sockets, so we need a system
# bus running before the libvirt daemons are useful via the standard URI.
# Idempotent: skips if dbus-daemon is already running. Checks /proc/*/comm
# directly because `pgrep` is not in this container image, and the socket
# file under /run can be a stale tmpfs leftover from a prior container.
# ---------------------------------------------------------------------------
if [ -z "$HAVE_SYSTEMD" ] && command -v dbus-daemon >/dev/null 2>&1; then
    if grep -q dbus-daemon /proc/[0-9]*/comm 2>/dev/null; then
        echo "==> dbus-daemon already running"
    else
        echo "==> Starting dbus-daemon (system bus)..."
        sudo rm -f /run/dbus/system_bus_socket
        sudo mkdir -p /run/dbus
        sudo dbus-daemon --system --fork --nopidfile
        for _ in 1 2 3; do
            [ -S /run/dbus/system_bus_socket ] && break
            sleep 1
        done
        if [ -S /run/dbus/system_bus_socket ]; then
            echo "    system bus socket ready at /run/dbus/system_bus_socket"
        else
            echo "    WARNING: dbus system bus socket did not appear within 3s"
        fi
    fi
fi

# ---------------------------------------------------------------------------
# Start the modular libvirt daemons (virtqemud, virtnetworkd, virtstoraged) so
# the community.libvirt Ansible modules and `virsh -c qemu:///system` all work.
# Without systemd we start each daemon directly. polkitd is not present in this
# container, so the image disables polkit auth in favour of
# socket-permission-only auth (auth_unix = "none"). Idempotent: skips daemons
# that already have a socket.
# ---------------------------------------------------------------------------
for d in virtqemud virtnetworkd virtstoraged; do
    if [ -n "$HAVE_SYSTEMD" ] || ! command -v "$d" >/dev/null 2>&1; then
        continue
    fi
    sock="/var/run/libvirt/${d}-sock"
    if [ -S "$sock" ]; then
        echo "==> $d already running"
        continue
    fi
    echo "==> Starting $d..."
    sudo mkdir -p /var/run/libvirt /var/log/libvirt
    sudo "$d" --daemon
    for _ in 1 2 3; do
        [ -S "$sock" ] && break
        sleep 1
    done
    if [ -S "$sock" ]; then
        echo "    $d socket ready at $sock"
    else
        echo "    WARNING: $d socket did not appear within 3s"
    fi
done

# ---------------------------------------------------------------------------
# t3 serve — T3 Code, a headless web GUI for the coding-agent CLIs in this
# image (codex/opencode/cursor-agent), started always-on.
# State (device pairing credentials, thread history) lives
# in ~/.t3, a persistent bind mount, so paired browsers survive container
# rebuilds. Binds all interfaces (the container is --network=host), so the
# service is reachable on every network the host is on. There is no
# password gate — device pairing is the only barrier, and a
# paired session executes arbitrary commands as this user — so anyone who
# can reach the port can attempt pairing. Acceptable for this trusted
# single-user homelab network; set T3CODE_HOST to a specific address (e.g.
# the tailnet IP) to narrow exposure. The pairing URL + QR code land in
# ~/.t3/serve.log on first start; manage/revoke devices with `t3 auth`.
# Idempotent: skips if the port is already being served.
# ---------------------------------------------------------------------------
if command -v t3 >/dev/null 2>&1; then
    T3_PORT="${T3CODE_PORT:-3773}"
    T3_HOST="${T3CODE_HOST:-0.0.0.0}"
    mkdir -p "$HOME/.t3"
    if [ -n "$HAVE_SYSTEMD" ]; then
        # The user service gets this shell's environment, so agents see the
        # same credentials helpers and PATH as a terminal in the container.
        echo "==> Starting t3code.service on ${T3_HOST}:${T3_PORT} (pairing info: ~/.t3/serve.log)..."
        XDG_RUNTIME_DIR="/run/user/$(id -u)"
        export XDG_RUNTIME_DIR T3_HOST
        for _ in $(seq 1 30); do
            systemctl --user list-units >/dev/null 2>&1 && break
            sleep 0.5
        done
        mapfile -t names < <(compgen -e | grep -E '^[A-Za-z_][A-Za-z0-9_]*$' | grep -vxE '_|PWD|OLDPWD|SHLVL')
        systemctl --user import-environment "${names[@]}"
        systemctl --user start t3code.service
        wait_for_listen "$T3_PORT" "t3 serve" "$HOME/.t3/serve.log"
    elif ss -ltnH 2>/dev/null | awk '{print $4}' | grep -qE "[:.]${T3_PORT}\$"; then
        echo "==> t3 serve already listening on :${T3_PORT}"
    else
        echo "==> Starting t3 serve on ${T3_HOST}:${T3_PORT} (pairing info: ~/.t3/serve.log)..."
        # setsid + wait_for_listen prevent the teardown race. t3 is the
        # last service this script starts, so
        # under the AAP bootstrap's postStart exec it sat closest to the
        # session teardown and was reliably reaped mid-startup.
        setsid nohup t3 serve --host "$T3_HOST" >> "$HOME/.t3/serve.log" 2>&1 < /dev/null &
        disown || true
        wait_for_listen "$T3_PORT" "t3 serve" "$HOME/.t3/serve.log"
    fi
fi
