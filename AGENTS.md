# AGENTS.md

This file is the single cross-agent source of truth for Codex, Claude Code,
Cursor agent, OpenCode, and other coding agents working in this repository.
`CLAUDE.md` is only a compatibility pointer to this file.

## Purpose

`igou-devenv` is a reproducible development environment for homelab
infrastructure work with OpenShift, Kubernetes, Ansible, Terraform, podman,
buildah, QEMU/libvirt, and related tooling.

This repo owns the local devcontainer definition, lifecycle scripts, local
helper commands, and tests for that development environment. The actual
infrastructure project repos are expected to be cloned separately under
`/workspace/`. Agent CLIs run directly from their installed binaries; this
repo does not ship agent launch wrappers.

## User Preferences

- Prefer declarative, Renovate-managed version pinning over ad hoc install
  logic.
- Preserve clean separation of concerns: base image plus overlays, standalone
  files instead of generated heredocs, repo-specific logic close to the repo
  that owns it.
- Design workspace handling so projects can be added or removed dynamically.
  Avoid tight coupling to the `igou-devenv` directory layout when functionality
  may later move to its own repo.
- Before changing release automation, mise management, QEMU/devcontainer
  behavior, consult the relevant `igou-docs/devenv/`
  note and verify it against the current implementation.
- For Codex: use the `adding-a-mise-tool` skill when adding or changing
  mise-managed CLI tools in this repo.

## Execution Models

Do not assume all paths through this repo have the same runtime capabilities.
See [igou-docs/devenv/Devenv Runtime Models and Capability Validation.md](https://github.com/igou-io/igou-docs/blob/main/devenv/Devenv%20Runtime%20Models%20and%20Capability%20Validation.md) for the detailed
matrix.

| Model | Entry point | Capability summary |
|---|---|---|
| Local full devcontainer | Cursor Dev Containers or `make up` | Docker-launched, privileged, host networking, `/dev` bind mount, Docker socket, persistent host config mounts, nested Podman/buildah support. Intended for David's trusted local dev machine. Not a security sandbox for untrusted agent execution. |
| Hermes docker-terminal container | Hermes docker terminal setting | Hermes enters whatever image Hermes is configured to use in a rootless Podman environment. It is not assumed to be this repo's full devcontainer. |
| CI/build environment | GitHub Actions/devcontainers CI | Builds and tests the devcontainer image. It should hard-fail on missing packages and broken commands, but should not hard-fail on namespace or bubblewrap runtime capabilities unless CI explicitly provides them. |

Hard execution-model rules:

- Do not assume Hermes has privileged mode, host networking, the host Docker
  socket, `/dev` bind mounts, nested Podman, or the same installed tools as
  the full devcontainer.
- The outer container is the primary isolation boundary for Hermes.
- When adding dependencies for Hermes, patch the image Hermes actually enters, rather than assuming the devenv image supplies them.
- Runtime capabilities such as user namespaces, mount namespaces, seccomp,
  Landlock, and bubblewrap must be tested inside the actual container where the
  agent runs.
- Do not claim a sandbox exists unless the relevant tool supports one and the runtime smoke test passes.
- OpenCode permissions are UX guardrails, not OS isolation.

## Common Commands

```bash
make build              # Build with a fresh Fedora base and current packages
make up                 # Build and start the full local devcontainer
make up-release         # Start full devcontainer from a published image tag
make rebuild            # Full rebuild from scratch (no cache)
make down               # Stop and remove the devcontainer
make shell              # Open bash shell in running devcontainer
make exec CMD="..."     # Run a one-off command in the devcontainer
make test               # Run all normal tests (alias for test-all)
make test-tools         # Hard package/command/Python/user-config checks
make test-podman        # Test nested Podman pull, run, and build
make test-env           # Test environment switching functions
make test-sandbox-primitives  # Diagnostic namespace/bubblewrap smoke test
make renovate-validate  # Validate renovate.json config
GITHUB_TOKEN=... make renovate-dry-run
make e2e                # Full end-to-end: rebuild devcontainer + all tests
make release            # Promote tested :latest to a CalVer tag + release
make release-dry-run    # Resolve + plan release only
make release-prepare    # Regenerate mise.lock on the open Renovate mise PR
```

Validation: push to a PR branch freely. The `main` ruleset requires a PR whose
`build` check (full image build plus `tests/ci-run.sh`) and `dependency-review`
pass, so that gates merges. Before pushing, run the local checks for what you
changed:

| Change | Local check |
|---|---|
| `renovate.json`, `renovate-base.json` | `make renovate-validate`; CI `coverage` runs `tests/test-renovate.mjs` |
| Shell scripts, dotfiles | The `shellcheck` command under Linting |
| `mise.toml` | `make mise-lock` and `make test-mise-lockfile`; commit both files |
| Dockerfile, requirements, lifecycle scripts | PR CI builds the image; run `make build` locally to get the image before pushing |

Never run `make rebuild` from inside the devcontainer. It replaces the
container you are running in.

## Architecture

```text
.devcontainer/
├── Dockerfile           # dnf packages, CLI binary downloads, mise bootstrap
├── containers-storage.conf
├── devcontainer.json    # full local devcontainer config and mounts
├── init.sh              # host-side initializeCommand
├── post-create.sh       # shell config, workspace file
├── post-start.sh        # SSH agent bootstrap, libvirt/dbus, t3 startup
├── rootfs/              # systemd units, T3 service and update policy copied into the image
├── hygiene.sh           # Writable-layer prune (nested podman, scratchpads, caches), from post-start
└── requirements.txt     # pinned Python packages
dotfiles/                # .bashrc, .bashrc.d/ (shell functions, sourced non-interactively too), tmux, workspace file
bin/                     # local infrastructure helper scripts
envs/                    # credential profiles with op:// references or literal values
tests/                   # devcontainer and helper-script tests
igou-docs/devenv/         # operational documentation and decision records (companion repo)
mise.toml / mise.lock    # mise-managed tool versions and per-asset checksums
renovate.json            # Renovate config
```

The devcontainer CLI boots the published image with systemd as PID 1, through the
`devcontainer.metadata` label; any other `docker run` keeps the normal command.
Only units listed in `rootfs/usr/share/devenv/systemd-units` may start, because
the full devcontainer is privileged and sees the host's `/dev`. T3 Code runs as
the user service `t3code.service`. Check it with
`tests/test-systemd.sh <image>`; run that against Docker, not in the devcontainer
you are using. An image built by `make up` has no label and starts T3 without
systemd.

Lifecycle hooks:

| Hook | Runs on | Script | Purpose |
|---|---|---|---|
| `initializeCommand` | Host | `.devcontainer/init.sh` | Create mount directories before build/start |
| `postCreateCommand` | Container | `.devcontainer/post-create.sh` | Configure shell, tmux, workspace |
| `postStartCommand` | Container | `.devcontainer/post-start.sh` | Start container-local ssh-agent (igou-docs/devenv/Devenv Environment and Credential Decisions.md), libvirt/dbus/t3 |

Python requirements are installed by `.devcontainer/Dockerfile` during the
image build. Rebuild the image after changing `.devcontainer/requirements.txt`.

## Where To Add Dependencies

| Dependency type | Add it here | Notes |
|---|---|---|
| OS packages required in the main devcontainer image | `.devcontainer/Dockerfile` dnf block | Use repo packages where available. Hard-test command availability in `tests/test-tools.sh` when the package is required. |
| Mise-managed CLI tools | `mise.toml` and `mise.lock` | Run `make mise-lock`; commit both files. Use the `adding-a-mise-tool` skill for Codex. |
| Python packages | `.devcontainer/requirements.txt` | Pin versions for Renovate's native manager. |
| Standalone binaries without a dependency ecosystem | Dedicated `.devcontainer/Dockerfile` ARG/RUN block | Keep rare. Use Renovate annotations and cryptographic or checksum verification. |
| Local helper scripts | `bin/` | These are symlinked into `~/bin` by `post-create.sh`. |
| Runtime config files | `dotfiles/` or the owning repo | Avoid large heredocs or generated multi-line files embedded in shell scripts or Dockerfiles. |
| Hermes dependencies | The image Hermes actually enters | Verify the dependency in that image. |

Where not to add dependencies:

- Do not use inline generated file definitions when a standalone file can be
  copied or installed.

## Sandbox And Capability Rules

Package availability and runtime capability are separate claims.

- `tests/test-tools.sh` is the hard package/command availability test.
- `tests/test-sandbox-primitives.sh` is a diagnostic runtime smoke test for
  user namespaces and bubblewrap. It is non-fatal by default for restricted CI
  or non-Hermes environments; set `REQUIRE_SANDBOX_PRIMITIVES=true` when the
  runtime must provide those primitives.
- A passing package check does not prove bubblewrap, user namespaces, mount
  namespaces, seccomp, or Landlock works in a given runtime.
- A sandbox claim must identify the tool and runtime tested.

Agent-specific guidance:

- Codex: Linux sandboxing expects bubblewrap or a compatible helper. The
  package must exist in the image where Codex runs, and runtime smoke tests must
  pass before claiming the sandbox works.
- Claude Code: Linux sandboxing expects bubblewrap and socat. Treat fail-closed
  behavior as true only when configured and verified in that runtime.
- Cursor agent: Linux sandboxing is Landlock/seccomp based when supported. Test
  inside the runtime before claiming support.
- OpenCode: permissions are UX guardrails, not native OS isolation. Isolate it
  with the outer container or VM.
- Pi-style agents and sandbox extensions commonly need bubblewrap, socat, and
  ripgrep. Test inside the runtime where they execute.

Do not say "agent containers have bubblewrap + seccomp sandbox" generically.
Say "tool-specific native sandboxing may be available; verified by tests" only
after the relevant test has actually passed.

## Key Design Decisions

- The full devcontainer is launched by Docker on the host, not Podman. Podman
  is used inside the full devcontainer for nested container workflows.
- The full devcontainer uses Docker `--privileged`, host networking, a host
  `/dev` bind mount, `/dev/fuse`, `/dev/net/tun`, and a Docker socket mount.
  This is acceptable for David's trusted single-user homelab workstation, but
  it is not a sandbox for untrusted agent execution.
- Repos are expected to be pre-cloned on the host at `~/workspace` and
  bind-mounted into the container. The devcontainer does not clone repos.
- Read-only mounts are used for `~/.ssh`, `~/.gitconfig`, and `~/.config/op`.
  Kube and tool state mounts are persistent because this is a development
  environment.
- `use <env>` resolves 1Password references with `op inject` and exports them
  in the current shell; `unuse <env>` removes them. Environment files in `envs/`
  contain only `op://` references.
- Python packages are installed directly with pip during the image build
  rather than isolated with pipx.
- Python itself comes from Fedora RPMs. Builds use `--pull --no-cache` and
  refresh distro packages; log the Python/Ansible versions and dependency checks.
  Do not add a Python source installer, custom Renovate tracker, or runtime manifest.
- Devenv has one stable channel: `main` uses stable Ansible Core and publishes
  `:latest` after the existing suite passes. Select released Fedora versions
  through Renovate's built-in endoflife-date datasource without digest pins,
  using the native interpreter. Core and Fedora upgrades require review.
  Published Ansible previews belong only to `igou-ansible`'s `prerelease` branch.
- The mise binary is bootstrapped by verifying release checksums with a pinned
  GPG fingerprint. Mise-managed tools are pinned in `mise.lock`, and
  `tests/test-mise.sh` audits the expected verification method.
- Claude Code, `codex`, Cursor agent, and OpenCode installed in the main devcontainer are
  pinned and Renovate-managed through the CLI SHA-recapture workflow.
  Claude uses an Anthropic-signed manifest instead of captured SHA ARGs and
  shares Codex/OpenCode's unrestricted schedule and release-age exemption.
  Persistent agent state is mounted from host directories, not baked into the
  image.
- QEMU/libvirt tooling is available in the full devcontainer for molecule
  provisioner work. `/dev/kvm` access depends on the host and the privileged
  `/dev` bind mount.
- Terminal and shell history persistence use tmux and
  `~/.local/share/igou-devenv`, which is bind-mounted by the full devcontainer.

## Mise Tool Bumps

Tools managed by mise are pinned in `mise.toml` with per-asset checksums in
`mise.lock`. Renovate bumps `mise.toml`; the lockfile must be regenerated
separately.

```bash
# 1. Edit mise.toml
# 2. Regenerate the lockfile
make mise-lock
# 3. Validate the lockfile; PR CI runs the full suite
make test-mise-lockfile
# 4. Commit mise.toml and mise.lock together
```

If `tests/test-mise.sh` reports a verification downgrade, update
`tests/mise-expected-verification.toml` only after confirming the upstream
change was deliberate.

## Release Notes

Weekly release automation uses three Monday schedules in the
`America/New_York` time zone so they stay aligned with Eastern time across DST:

- `build.yaml` runs at 00:17, builds and tests the devcontainer, and publishes
  `:latest`.
- `release-prepare.yaml` runs at 00:47, regenerates `mise.lock` on the open
  Renovate mise PR, and enables GitHub auto-merge with `RELEASE_PAT`.
- `release.yaml` runs at 02:17 and promotes the already-tested
  `ghcr.io/igou-io/igou-devenv:latest` image by digest to an immutable
  `:YYYY.MM.DD` tag, creates a `vYYYY.MM.DD` git tag, and publishes a GitHub
  Release. It does not rebuild the image.

Manual release targets are `make release`, `make release-dry-run`, and
`make release-prepare`.

## Linting

```bash
shellcheck .devcontainer/post-create.sh .devcontainer/post-start.sh .devcontainer/hygiene.sh .devcontainer/init.sh dotfiles/.bashrc dotfiles/.bashrc.d/*.sh tests/*.sh bin/resolve-profile bin/ensure-ssh-agent
```

## Documentation ownership

Operational runbooks and durable architecture decisions belong in
`/workspace/igou-docs`. Keep implementation plans in the conversation; if a
persistent record is needed, write a concise decision note in that vault.
Do not create `docs/superpowers/` or repository-local agent execution plans.
Keep public API/collection documentation, READMEs, and agent instructions
beside the code. Update the relevant vault note when behavior changes.
