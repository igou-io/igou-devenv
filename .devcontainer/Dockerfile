FROM registry.fedoraproject.org/fedora:45

# Create igou user. UID 1000 is a conventional default; the devcontainer runtime's
# updateRemoteUserUID remaps it to match the host user at startup.
# Fedora uses 'wheel' group for sudo access.
RUN dnf --refresh upgrade -y && dnf install -y sudo && \
    groupadd -g 1000 igou && \
    useradd -m -s /bin/bash -u 1000 -g 1000 -G wheel igou && \
    echo "igou ALL=(ALL) NOPASSWD:ALL" > /etc/sudoers.d/igou && \
    chmod 440 /etc/sudoers.d/igou && \
    chmod 640 /etc/shadow && \
    dnf clean all

# Additional packages from dnf — includes podman/buildah/skopeo for
# native OCI image workflows alongside the Docker CLI compatibility
#
# Python and native extension headers come from Fedora's repositories.
RUN dnf install -y \
    python3 \
    python3-pip \
    python3-devel \
    python-unversioned-command \
    bubblewrap \
    git \
    wget \
    curl \
    dbus-daemon \
    tar \
    xz \
    gcc \
    libvirt-devel \
    pkgconf-pkg-config \
    podman \
    buildah \
    skopeo \
    fuse-overlayfs \
    slirp4netns \
    jq \
    openssl \
    ShellCheck \
    make \
    sshpass \
    gnupg2 \
    genisoimage \
    tree \
    7zip \
    procps-ng \
    openssh-clients \
    iputils \
    libatomic \
    libvirt-client \
    libvirt-daemon \
    libvirt-daemon-config-network \
    libvirt-daemon-driver-qemu \
    libvirt-daemon-driver-storage-core \
    nfs-utils \
    bind-utils \
    edk2-ovmf \
    file \
    htop \
    iperf3 \
    minicom \
    rsync \
    ripgrep \
    screen \
    tmux \
    tftp \
    unzip \
    util-linux \
    vim-enhanced \
    xorriso \
    fping \
    ipmitool \
    iproute \
    lvm2 \
    mdadm \
    mtr \
    nmap \
    nmap-ncat \
    parted \
    qemu-img \
    qemu-system-x86-core \
    smartmontools \
    net-snmp-utils \
    socat \
    strace \
    sysstat \
    tcpdump \
    traceroute \
    whois \
    wireguard-tools \
    && dnf clean all \
    && rm -rf /var/cache/dnf \
    && rm -rf /usr/share/doc /usr/share/man /usr/share/i18n/locales /usr/share/locale \
    && chmod u+s /usr/bin/newuidmap /usr/bin/newgidmap

# Libvirt packages create libvirt + kvm groups at install time. Add igou
# so it can talk to /var/run/libvirt/virtqemud-sock and open /dev/kvm
# without sudo. (Privileged mode + /dev bind-mount makes /dev/kvm
# world-accessible in practice; this is belt-and-suspenders for the
# socket-permission case and for any future tightening of host permissions.)
RUN usermod -aG libvirt,kvm igou

# ---------------------------------------------------------------------------
# 1Password CLI (installed via rpm repo)
# ---------------------------------------------------------------------------
RUN rpm --import https://downloads.1password.com/linux/keys/1password.asc && \
    printf '%s\n' \
        '[1password]' \
        'name=1Password Stable' \
        'baseurl=https://downloads.1password.com/linux/rpm/stable/$basearch' \
        'enabled=1' \
        'gpgcheck=1' \
        'gpgkey=https://downloads.1password.com/linux/keys/1password.asc' \
    > /etc/yum.repos.d/1password.repo && \
    dnf install -y 1password-cli && \
    dnf clean all

# ---------------------------------------------------------------------------
# Docker CLI (via Docker's official rpm repo — talks to host via socket mount)
# ---------------------------------------------------------------------------
RUN curl -fsSL https://download.docker.com/linux/fedora/docker-ce.repo \
    -o /etc/yum.repos.d/docker-ce.repo && \
    dnf install -y docker-ce-cli && \
    dnf clean all

# ---------------------------------------------------------------------------
# PAM fix: minimal RPM images can ship system-auth as a dangling symlink to
# /etc/authselect/system-auth (authselect is pulled in as a dependency but
# no profile is configured in a minimal container). Replace it so sudo works.
# ---------------------------------------------------------------------------
RUN rm -f /etc/pam.d/system-auth && \
    printf '%s\n' \
        '#%PAM-1.0' \
        'auth      sufficient  pam_rootok.so' \
        'auth      sufficient  pam_unix.so' \
        'account   sufficient  pam_unix.so' \
        'password  sufficient  pam_unix.so' \
        'session   sufficient  pam_unix.so' \
    > /etc/pam.d/system-auth

# ---------------------------------------------------------------------------
# CLI tools — pinned versions managed by Renovate
# ---------------------------------------------------------------------------

# ---------------------------------------------------------------------------
# Mise — declarative tool manager. The bootstrap binary is verified against
# mise's GPG-signed release checksums; once installed, mise verifies all
# subsequent tools via aqua-registry's per-tool config (cosign/SLSA/GPG/SHA256).
# See igou-docs/devenv/Devenv Design Decisions and History.md
#
# Trust anchor is the pinned key fingerprint below (rsa4096, expires 2028-01-02):
# the key is fetched from mise's HTTPS endpoint at build time but rejected unless
# its fingerprint matches AND the checksums carry a VALIDSIG from it. Renovate
# bumps MISE_VERSION only — there is no per-version SHA to maintain.
# Key UID (cross-checked at keys.openpgp.org and https://mise.jdx.dev/gpg-key.pub):
# "mise releases <release@mise.jdx.dev>"
# renovate: datasource=github-releases depName=jdx/mise
ARG MISE_VERSION="v2026.12.10"
ARG MISE_GPG_FPR="24853EC9F655CE80B48E6C3A8B81C9D17413A06D"
ARG MISE_GPG_URL="https://mise.jdx.dev/gpg-key.pub"
RUN set -eux; \
    ARCH_RAW=$(uname -m); \
    case "$ARCH_RAW" in \
      x86_64)  ARCH="x64" ;; \
      aarch64) ARCH="arm64" ;; \
      *) echo "Unsupported arch: $ARCH_RAW" >&2; exit 1 ;; \
    esac; \
    TARBALL="mise-${MISE_VERSION}-linux-${ARCH}.tar.gz"; \
    BASE="https://github.com/jdx/mise/releases/download/${MISE_VERSION}"; \
    WORK=$(mktemp -d); \
    export GNUPGHOME="$WORK/gnupg"; \
    mkdir -p -m 0700 "$GNUPGHOME"; \
    cd "$WORK"; \
    curl -fsSL -o key.asc "${MISE_GPG_URL}"; \
    gpg --batch --import key.asc; \
    # Reject any key whose fingerprint doesn't match the pinned anchor.
    gpg --list-keys --with-colons --with-fingerprint \
      | awk -F: '$1=="fpr"{print $10}' \
      | grep -qFx "${MISE_GPG_FPR}"; \
    curl -fsSL -o "$TARBALL" "${BASE}/${TARBALL}"; \
    curl -fsSL -o SHASUMS256.asc "${BASE}/SHASUMS256.asc"; \
    # Require a good clearsigned-checksums signature from our pinned key.
    gpg --batch --status-fd 1 --verify SHASUMS256.asc 2>/dev/null \
      | grep -qF "VALIDSIG ${MISE_GPG_FPR}"; \
    # Verify the tarball against its checksum from the signed list.
    gpg --batch --decrypt SHASUMS256.asc 2>/dev/null \
      | awk -v f="./${TARBALL}" '$2==f{print $1"  "f}' \
      | sha256sum -c -; \
    tar -xz --strip-components=2 -C /usr/local/bin -f "$TARBALL" mise/bin/mise; \
    chmod +x /usr/local/bin/mise; \
    cd / && rm -rf "$WORK"; \
    mise --version

# ---------------------------------------------------------------------------
# Tool installation via mise. mise.toml is the source of truth; mise.lock
# pins per-platform asset URLs + SHA256s. locked=true (in mise.toml settings)
# fails the build if anything drifts.
# ---------------------------------------------------------------------------
COPY mise.toml mise.lock /etc/mise/
COPY aqua-registry/ /etc/mise/aqua-registry/
ENV MISE_DATA_DIR=/opt/mise \
    MISE_GLOBAL_CONFIG_FILE=/etc/mise/mise.toml \
    MISE_TRUSTED_CONFIG_PATHS=/etc/mise/mise.toml
# GITHUB_TOKEN is consumed by mise's GitHub-attestations / aqua release-tag
# lookups during install. The 60/hr unauthenticated quota is too small to
# survive a full rebuild of 21 aqua-managed tools; the token bumps it to
# 5000/hr.
#
# Provided via a BuildKit secret mount (--mount=type=secret), so the value is
# NEVER written to an image layer or recorded in build history. CI builds pass
# it with `docker buildx build --secret id=github_token,env=GITHUB_TOKEN` and do
# NOT set the build ARG, so the published image is token-free. The ARG below is
# only a fallback for local `make`/Cursor builds, which can't pass a build secret
# through devcontainer.json — a token baked into a local, never-published image
# is acceptable. (Build args leak into image history; secrets do not.)
ARG GITHUB_TOKEN=""
RUN --mount=type=secret,id=github_token set -eux; \
    set +x; \
    export GITHUB_TOKEN="$(cat /run/secrets/github_token 2>/dev/null || printf '%s' "${GITHUB_TOKEN}")"; \
    set -x; \
    # gcc-c++: node-gyp toolchain for node-pty, the one allow_builds package of
    # npm:t3 (no linux prebuild shipped). Build-time only — removed below so
    # the image doesn't grow a C++ compiler. make/python3 are image packages.
    dnf install -y gcc-c++; \
    mise install --yes; \
    dnf remove -y gcc-c++; \
    dnf clean all; \
    # Symlink installed binaries into /usr/local/bin so they're on PATH
    # for any user without shell activation. mise's per-tool layout is not
    # uniform (some use a bin/ subdir, most put the binary at the install
    # root) — `mise bin-paths` reports each tool's actual bin directory.
    # `-L` is required because http:-backend tools' install dirs are
    # themselves symlinks into /opt/mise/http-tarballs/<hash> — without it
    # find won't traverse past the symlink and the binaries get skipped.
    mise bin-paths | while IFS= read -r d; do \
      find -L "$d" -maxdepth 1 -type f -executable ! -name kubectl \
        -exec ln -sf {} /usr/local/bin/ \;; \
    done; \
    # The oc archive also ships kubectl. Select the standalone upstream tool
    # explicitly so its independently managed version always owns the command.
    ln -sf "$(mise which kubectl --tool kubectl)" /usr/local/bin/kubectl; \
    test "$(readlink -f /usr/local/bin/kubectl)" = \
      "$(readlink -f "$(mise which kubectl --tool kubectl)")"; \
    kubectl version --client

# oc: migrated to mise (see mise.toml / mise.lock / aqua-registry/oc-postinstall.sh).
# Same GPG trust anchor (Red Hat key 567E347AD0044ADE55BA8A5F199E2F91FD431D51),
# now invoked via mise's postinstall hook after the http-backend download.

# virtctl: migrated to mise via the http
# backend (see mise.toml / mise.lock). Same blake3-TOFU trust floor as the
# previous inline blocks, but managed through the shared lockfile.

# ---------------------------------------------------------------------------
# Python packages — pinned versions managed by Renovate (requirements.txt)
# ---------------------------------------------------------------------------
COPY .devcontainer/requirements.txt /tmp/requirements.txt
RUN python3 -m pip install --break-system-packages --ignore-installed -r /tmp/requirements.txt && \
    rm /tmp/requirements.txt

# ghapp CLI only, for Hermes session pods that run this image and mint tokens
# from their in-cluster broker (GHAPP_BROKER_URL). The devcontainer itself uses
# the gh login below: no ghapp config or credential helper is wired here.
# renovate: datasource=github-tags depName=david-igou/hermes_github_app_plugin
ARG GHAPP_VERSION="v0.3.0"
RUN python3 -m pip install --break-system-packages \
      "hermes-github-app-plugin @ git+https://github.com/david-igou/hermes_github_app_plugin@${GHAPP_VERSION}"

# ---------------------------------------------------------------------------
# GitHub auth — the gh CLI's own login (~/.config/gh, bind-mounted from the
# host). gh is the git credential helper for github.com at the SYSTEM scope:
# the per-user ~/.gitconfig is bind-mounted read-only, so `gh auth setup-git`
# can't write there. T3 Code reads the same login via `gh auth token`. See
# README "GitHub Authentication".
# ---------------------------------------------------------------------------
RUN for host in https://github.com https://gist.github.com; do \
      git config --system credential."$host".helper '!/usr/local/bin/gh auth git-credential'; \
    done

# Configure podman for rootless operation inside a container
RUN mkdir -p /home/igou/.config/containers
COPY .devcontainer/containers-storage.conf /home/igou/.config/containers/storage.conf
RUN chown -R igou:igou /home/igou/.config

# Claude Code — native binary verified against Anthropic's GPG-signed manifest.
# Renovate tracks the npm release version in the shared coding-agent CLI group.
# The signed manifest supplies per-platform checksums, so version bumps need no
# SHA recapture. Like Codex/OpenCode, Claude bypasses the release-age delay.
# renovate: datasource=npm depName=@anthropic-ai/claude-code
ARG CLAUDE_CODE_VERSION="2.1.358"
ARG CLAUDE_CODE_PGP_FPR="31DDDE24DDFAB679F42D7BD2BAA929FF1A7ECACE"
# Keep image pins authoritative rather than updating binaries at runtime.
ENV DISABLE_AUTOUPDATER=1
USER igou
RUN set -eux; \
    ARCH_RAW=$(uname -m); \
    case "$ARCH_RAW" in \
      x86_64)  ARCH="x64" ;; \
      aarch64) ARCH="arm64" ;; \
      *) echo "Unsupported arch: $ARCH_RAW" >&2; exit 1 ;; \
    esac; \
    BASE="https://downloads.claude.ai/claude-code-releases/${CLAUDE_CODE_VERSION}"; \
    WORK=$(mktemp -d); \
    export GNUPGHOME="$WORK/gnupg"; \
    mkdir -m 0700 "$GNUPGHOME"; \
    cd "$WORK"; \
    curl -fsSL -o key.asc https://downloads.claude.ai/keys/claude-code.asc; \
    gpg --batch --import key.asc; \
    gpg --batch --export "${CLAUDE_CODE_PGP_FPR}" > release-key.gpg; \
    curl -fsSL -o manifest.json "${BASE}/manifest.json"; \
    curl -fsSL -o manifest.json.sig "${BASE}/manifest.json.sig"; \
    gpgv --keyring "$WORK/release-key.gpg" manifest.json.sig manifest.json; \
    EXPECTED_SHA=$(jq -er --arg version "$CLAUDE_CODE_VERSION" --arg platform "linux-${ARCH}" \
      'select(.version == $version) | .platforms[$platform].checksum | select(test("^[0-9a-f]{64}$"))' manifest.json); \
    curl -fsSL -o claude "${BASE}/linux-${ARCH}/claude"; \
    echo "${EXPECTED_SHA}  claude" | sha256sum -c -; \
    mkdir -p "$HOME/.local/share/claude/versions" "$HOME/.local/bin"; \
    install -m 0755 claude "$HOME/.local/share/claude/versions/${CLAUDE_CODE_VERSION}"; \
    ln -sfn "$HOME/.local/share/claude/versions/${CLAUDE_CODE_VERSION}" "$HOME/.local/bin/claude"; \
    cd / && rm -rf "$WORK"; \
    "$HOME/.local/bin/claude" --version
USER root

# Refuse to install unsigned upstream Cursor releases
# younger than this many days. Defense-in-depth against compromised releases
# that haven't been publicly noticed yet — mirrors the coding-agent
# `minimumReleaseAge: 3 days` packageRule in renovate.json at the build layer,
# so it applies even if Renovate is bypassed by a direct edit. 3 days (not the
# global 10): coding-agent CLIs ship harness fixes weekly and staleness has
# real cost on the Hermes terminal backend; everything else keeps the 10-day
# gate from renovate-base.json. Override at build time with:
#   --build-arg MINIMUM_RELEASE_AGE_DAYS=0
ARG MINIMUM_RELEASE_AGE_DAYS=3

# Cursor agent CLI — pinned + SHA256-verified + release-age gated. No upstream
# SHASUMS file is published; SHAs must be re-captured on version bumps.
# Manual update process:
#   curl -sL https://cursor.com/install | grep -oP "lab/\K[0-9a-zA-Z.-]+"
#   curl -sL "https://downloads.cursor.com/lab/<VER>/linux/x64/agent-cli-package.tar.gz" | sha256sum
#   (repeat for arm64)
# renovate: datasource=custom.cursor-agent depName=cursor-agent versioning=loose
ARG CURSOR_AGENT_VERSION="2026.12.29-c9d2c23"
ARG CURSOR_AGENT_SHA256_X64="a3e30342107d18925ec8f0caaddfdaea187ea05b7d8498259c34e3bbb5635094"
ARG CURSOR_AGENT_SHA256_ARM64="9e4036633c7f34754a335156876a5bd257c97387e8f2de39277205ecbaaa004d"
USER igou
RUN set -eux; \
    ARCH_RAW=$(uname -m); \
    case "$ARCH_RAW" in \
      x86_64)  ARCH="x64";   EXPECTED_SHA="${CURSOR_AGENT_SHA256_X64}" ;; \
      aarch64) ARCH="arm64"; EXPECTED_SHA="${CURSOR_AGENT_SHA256_ARM64}" ;; \
      *) echo "Unsupported arch: $ARCH_RAW" >&2; exit 1 ;; \
    esac; \
    # Release-age gate: Cursor version strings are YYYY.MM.DD-<short-sha>, so we
    # parse the date directly from the pinned version — no upstream API call.
    DATE_PART="${CURSOR_AGENT_VERSION%-*}"; \
    case "$DATE_PART" in \
      [0-9][0-9][0-9][0-9].[0-9][0-9].[0-9][0-9]) ;; \
      *) echo "Unexpected Cursor version format (expected YYYY.MM.DD-<sha>): ${CURSOR_AGENT_VERSION}" >&2; exit 1 ;; \
    esac; \
    RELEASE_EPOCH=$(date -u -d "$(echo "$DATE_PART" | tr . -)" +%s); \
    AGE_DAYS=$(( ($(date -u +%s) - RELEASE_EPOCH) / 86400 )); \
    if [ "$AGE_DAYS" -lt "${MINIMUM_RELEASE_AGE_DAYS}" ]; then \
      echo "Cursor agent ${CURSOR_AGENT_VERSION} is only ${AGE_DAYS} days old (minimum: ${MINIMUM_RELEASE_AGE_DAYS}). Wait, or override with --build-arg MINIMUM_RELEASE_AGE_DAYS=0." >&2; \
      exit 1; \
    fi; \
    URL="https://downloads.cursor.com/lab/${CURSOR_AGENT_VERSION}/linux/${ARCH}/agent-cli-package.tar.gz"; \
    DEST="$HOME/.local/share/cursor-agent/versions/${CURSOR_AGENT_VERSION}"; \
    WORK=$(mktemp -d); \
    cd "$WORK"; \
    curl -fsSL -o agent.tar.gz "$URL"; \
    echo "${EXPECTED_SHA}  agent.tar.gz" | sha256sum -c -; \
    mkdir -p "$DEST" "$HOME/.local/bin"; \
    tar -xzf agent.tar.gz -C "$DEST" --strip-components=1; \
    ln -sfn "$DEST/cursor-agent" "$HOME/.local/bin/agent"; \
    ln -sfn "$DEST/cursor-agent" "$HOME/.local/bin/cursor-agent"; \
    cd / && rm -rf "$WORK"; \
    "$HOME/.local/bin/agent" --version
USER root

# OpenCode 2 CLI — pinned + SHA256-verified from
# @opencode/cli npm packages. SHAs must be re-captured on version bumps.
# On Renovate bumps cli-sha-recapture.yaml
# (bin/release-prepare-clis) recaptures these ARGs automatically; for a manual
# bump:
#   curl -fsSL https://registry.npmjs.org/@opencode/cli-linux-x64/-/cli-linux-x64-X.Y.Z.tgz | sha256sum
#   (repeat for arm64)
# OpenCode bypasses the release-age delay; per-architecture SHA256 verification
# remains mandatory, matching Codex.
# renovate: datasource=npm depName=@opencode/cli
ARG OPENCODE_VERSION="2.7.0"
ARG OPENCODE_SHA256_X64="f639c89ca8bf2f48f38f24aef00120238594540cacf89f32272e16dcc2e996e1"
ARG OPENCODE_SHA256_ARM64="c6ce12e19eb0f8fd62f2f6e9c711c468ffded55ab4c1e76dc1b44c034f8446e6"
# Shell functions + the profile resolver baked into the image so NON-devcontainer
# consumers (Hermes kubernetes-backend session pods run this image with
# BASH_ENV=/home/igou/.bashrc and no /workspace/igou-devenv checkout) get
# use()/resolve-profile and the AGENT_PROFILE hook (dotfiles/.bashrc.d/05-agent-profile.sh)
# that activates an ExternalSecret-rendered env catalog. post-create.sh
# re-copies the same files in the devcontainer, so both paths stay identical.
COPY --chown=igou:igou dotfiles/.bashrc /home/igou/.bashrc
COPY --chown=igou:igou dotfiles/.bashrc.d/ /home/igou/.bashrc.d/
COPY --chown=igou:igou bin/resolve-profile /home/igou/.local/bin/resolve-profile
# Read-only infra CLIs for scoped sessions (TrueNAS JSON-RPC, RouterOS api-ssl):
# agents call `truenas-ro system.info` / `routeros-ro all system/resource` instead
# of hand-writing the protocol dance (an SRE run once failed TrueNAS auth for that).
COPY --chown=igou:igou bin/truenas-ro /home/igou/.local/bin/truenas-ro
COPY --chown=igou:igou bin/routeros-ro /home/igou/.local/bin/routeros-ro
COPY --chown=igou:igou bin/ocp-alerts /home/igou/.local/bin/ocp-alerts
COPY --chown=igou:igou bin/ocp-logs /home/igou/.local/bin/ocp-logs
USER igou
RUN set -eux; \
    ARCH_RAW=$(uname -m); \
    case "$ARCH_RAW" in \
      x86_64)  ARCH="x64";   EXPECTED_SHA="${OPENCODE_SHA256_X64}" ;; \
      aarch64) ARCH="arm64"; EXPECTED_SHA="${OPENCODE_SHA256_ARM64}" ;; \
      *) echo "Unsupported arch: $ARCH_RAW" >&2; exit 1 ;; \
    esac; \
    TARBALL="cli-linux-${ARCH}-${OPENCODE_VERSION}.tgz"; \
    URL="https://registry.npmjs.org/@opencode/cli-linux-${ARCH}/-/${TARBALL}"; \
    DEST="$HOME/.opencode/bin"; \
    WORK=$(mktemp -d); \
    cd "$WORK"; \
    curl -fsSL -o "$TARBALL" "$URL"; \
    echo "${EXPECTED_SHA}  ${TARBALL}" | sha256sum -c -; \
    mkdir -p "$DEST" "$HOME/.local/bin"; \
    tar -xzf "$TARBALL" -C "$DEST" --strip-components=2 package/bin/opencode; \
    chmod +x "$DEST/opencode"; \
    chmod +x "$HOME/.local/bin/resolve-profile" "$HOME/.local/bin/truenas-ro" "$HOME/.local/bin/routeros-ro" "$HOME/.local/bin/ocp-alerts" "$HOME/.local/bin/ocp-logs"; \
    ln -sfn "$DEST/opencode" "$HOME/.local/bin/opencode"; \
    cd / && rm -rf "$WORK"; \
    "$HOME/.local/bin/opencode" --version
USER root

# codex CLI (OpenAI) — pinned + SHA256-verified from the
# openai/codex "package" release assets. The native installer
# (https://chatgpt.com/codex/install.sh) lays the standalone payload under
# ~/.codex/packages/standalone; we instead extract it to ~/.local/share/codex
# so the bind-mounted ~/.codex config/auth/state directory is never shadowed
# by an image-baked payload.
# Per-asset SHA256s are published in the release's codex-package_SHA256SUMS;
# cli-sha-recapture.yaml (bin/release-prepare-clis) re-captures them on
# Renovate bumps; for a manual bump:
#   V=0.137.0; curl -fsSL https://github.com/openai/codex/releases/download/rust-v$V/codex-package_SHA256SUMS | grep linux-musl
# Tags are rust-vX.Y.Z, so extractVersion strips the prefix for Renovate.
# Codex bypasses the release-age delay; per-architecture SHA256 verification
# and the required build/tests remain the install gate.
# renovate: datasource=github-releases depName=openai/codex extractVersion=^rust-v(?<version>.+)$
ARG CODEX_VERSION="0.180.0"
ARG CODEX_SHA256_X64="2cb8bcc392ab7d5a18e767bbd7350fbd88d499ada25d6ba7baaf33dc10b70cb2"
ARG CODEX_SHA256_ARM64="bb96fb69894e0047233cb116a231cb14048c48245dd3a78cc4133925e5c580d8"
USER igou
RUN set -eux; \
    ARCH_RAW=$(uname -m); \
    case "$ARCH_RAW" in \
      x86_64)  TARGET="x86_64-unknown-linux-musl";  EXPECTED_SHA="${CODEX_SHA256_X64}" ;; \
      aarch64) TARGET="aarch64-unknown-linux-musl"; EXPECTED_SHA="${CODEX_SHA256_ARM64}" ;; \
      *) echo "Unsupported arch: $ARCH_RAW" >&2; exit 1 ;; \
    esac; \
    TAG="rust-v${CODEX_VERSION}"; \
    TARBALL="codex-package-${TARGET}.tar.gz"; \
    URL="https://github.com/openai/codex/releases/download/${TAG}/${TARBALL}"; \
    DEST="$HOME/.local/share/codex/${CODEX_VERSION}-${TARGET}"; \
    WORK=$(mktemp -d); \
    cd "$WORK"; \
    curl -fsSL -o "$TARBALL" "$URL"; \
    echo "${EXPECTED_SHA}  ${TARBALL}" | sha256sum -c -; \
    mkdir -p "$DEST" "$HOME/.local/bin"; \
    tar -xzf "$TARBALL" -C "$DEST"; \
    chmod 0755 "$DEST/bin/codex" "$DEST/codex-path/rg"; \
    if [ -f "$DEST/codex-resources/bwrap" ]; then chmod 0755 "$DEST/codex-resources/bwrap"; fi; \
    ln -sfn "$DEST/bin/codex" "$HOME/.local/bin/codex"; \
    cd / && rm -rf "$WORK"; \
    "$HOME/.local/bin/codex" --version
USER root

# tmux session-persistence plugins (resurrect + continuum), baked so there is no
# runtime network fetch / TPM. Pinned to commits — tmux-resurrect publishes no
# releases, so both are tracked by commit SHA (bump by hand). Loaded by
# ~/.tmux.conf; the save dir lives on the ~/.local/share/igou-devenv bind mount.
ARG TMUX_RESURRECT_SHA="cff343cf9e81983d3da0c8562b01616f12e8d548"
ARG TMUX_CONTINUUM_SHA="0698e8f4b17d6454c71bf5212895ec055c578da0"
RUN set -eux; \
    git clone https://github.com/tmux-plugins/tmux-resurrect /opt/tmux-plugins/tmux-resurrect; \
    git -C /opt/tmux-plugins/tmux-resurrect checkout "$TMUX_RESURRECT_SHA"; \
    git clone https://github.com/tmux-plugins/tmux-continuum /opt/tmux-plugins/tmux-continuum; \
    git -C /opt/tmux-plugins/tmux-continuum checkout "$TMUX_CONTINUUM_SHA"; \
    rm -rf /opt/tmux-plugins/*/.git

# ---------------------------------------------------------------------------
# systemd for the full devcontainer, so T3 Code can keep its server responsive
# while agents are busy. Only the devcontainer CLI starts it, through the
# metadata label below; `docker run`, Hermes and Dev Spaces are unaffected.
#
# The full devcontainer is privileged and sees the host's /dev, so nothing may
# start unless rootfs/usr/share/devenv/systemd-units lists it: Fedora's defaults
# include fstrim, raid-check, smartd, udev and sysctl, which would act on the
# host. /tmp stays on the container's disk and is never aged out.
# ---------------------------------------------------------------------------
COPY .devcontainer/rootfs/ /
RUN set -eux; \
    systemctl enable devenv-docker-group.service; \
    find /usr/lib/systemd/system /etc/systemd/system -path '*.wants/*' ! -name '*.target' -printf '%f\n' \
        | sort -u | grep -vxFf /usr/share/devenv/systemd-units > /tmp/masked-units; \
    printf '%s\n' console-getty.service getty@.service nfs-client.target serial-getty@.service tmp.mount >> /tmp/masked-units; \
    while IFS= read -r unit; do ln -sfn /dev/null "/etc/systemd/system/$unit"; done < /tmp/masked-units; \
    rm /tmp/masked-units; \
    mkdir -p /etc/systemd/system-generators /var/lib/systemd/linger; \
    for generator in /usr/lib/systemd/system-generators/*; do \
        ln -s /dev/null "/etc/systemd/system-generators/$(basename "$generator")"; \
    done; \
    touch /var/lib/systemd/linger/igou; \
    for daemon in virtqemud virtnetworkd virtstoraged; do \
        sed -i -e 's/^#auth_unix_ro = "polkit"/auth_unix_ro = "none"/' \
            -e 's/^#auth_unix_rw = "polkit"/auth_unix_rw = "none"/' "/etc/libvirt/$daemon.conf"; \
    done
LABEL devcontainer.metadata='[{"entrypoint":"exec /usr/local/bin/devenv-init"}]'

# Make the igou home traversable by other UIDs.
#
# useradd gives /home/igou mode 0700, which is right for a devcontainer where
# you ARE igou. It is wrong for every runtime that assigns a UID of its own:
# OpenShift runs containers as an arbitrary UID in group 0, and Kubernetes
# pods may set any runAsUser. Those processes cannot traverse a 0700 home, so
# the whole user-installed toolchain under ~/.local/bin — codex, opencode,
# cursor-agent, agent — is unreachable no matter what PATH says.
# The binaries are already world-executable; only the home's search bit is in
# the way.
#
# 0755 grants traverse+read, not write: another UID can RUN the tools but
# cannot modify them, and secrets are never baked here. State directories such
# as ~/.codex are bind-mounted or injected at runtime. Consumers that need a
# writable home should point HOME (or CODEX_HOME, ...) at
# their own writable path.
RUN chmod 0755 /home/igou

# ---------------------------------------------------------------------------
# OpenShift Dev Spaces compatibility (see devfile.yaml): workspace pods run
# with an arbitrary UID in the root group (restricted SCC), not as igou/1000.
# Root-group ownership + group-write on the home tree lets that UID use HOME;
# a writable /etc/passwd lets devspaces-bootstrap.sh register the runtime UID
# (as "igou", so igou's /etc/subuid ranges keep rootless podman working).
# No-op for the docker/devcontainer path, which still runs as igou. The
# chgrp/chmod rewrites the touched files into this layer — an accepted image
# size cost, kept last so it never invalidates earlier layers.
# ---------------------------------------------------------------------------
ENV HOME=/home/igou

# Keep runtime diagnostics in the build log. Ansible creates ~/.ansible/tmp,
# so run as igou before applying the shared-home permissions below.
USER igou
RUN python3 --version && rpm -q python3 python3-libs && ansible --version && python3 -m pip check
USER root

RUN chgrp -R 0 /home/igou /etc/passwd /etc/group && \
    chmod -R g=u /home/igou /etc/passwd /etc/group

WORKDIR /workspace
