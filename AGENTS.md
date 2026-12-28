# AGENTS.md

## Project

Homelab provisioning repo. Uses **Ansible** for host configuration and **Docker Compose** for services deployed remotely.

Project setup uses go-task @Taskfile.dist.yaml to setup and develop the project.
Dependencies used in this project are installed by `mise` and defined in `mise.toml`.

Secrets for each docker context are defined in a `sops.env` file that's encrypted with Sops. Don't read these files.

## Verification

This is a **public repository**. Before committing, run `task check` and confirm no secrets or private details (domains, emails, tokens, hardware serials) appear in tracked files or comments:

```sh
task check     # sops encryption, docker compose config, shellcheck, prettier, ansible-lint
task security  # scan full git history with betterleaks
```

When explicitly asked to push, run `task security` first and verify CI passes afterward with `gh run watch`.

## Deploying Docker Services

Stacks are `homelab` (host `harambe`) and `net` (host `sienna`).

Redeploy a single service when only compose/env changed:

```sh
task docker:<stack> run=compose -- up -d <service>
# Pull latest image and/or force recreate in one SOPS decrypt:
task docker:<stack> run=compose -- up -d --pull always --force-recreate <service>
```

If files under `docker/<stack>/config/` or file-backed secrets changed, run `run=up` instead—`run=compose` does not sync `config/`, sync secrets, or set `CONFIG_HASH`. Extra flags/services after `--` are passed to `docker compose up`:

```sh
task docker:<stack> run=up
task docker:<stack> run=up -- --force-recreate <service>
```

Validate or inspect a service:

```sh
task docker:<stack> run=verify
task docker:<stack> run=compose -- ps <service>
task docker:<stack> run=compose -- logs --tail 50 <service>
```

Each `task docker:*` invocation decrypts `sops.env` (which may trigger a Touch ID prompt), so combine flags into one command rather than running separate `pull` and `up` calls.

## Structure

- `ansible/` — playbooks, roles, and host vars (some encrypted with SOPS)
- `docker/homelab/` — main homelab services compose files
- `docker/net/` — network utility services
- `Taskfile.dist.yaml` — primary entrypoint for all operations

## Conventions

- Secrets are encrypted with SOPS; never commit plaintext secrets
- Use `task` (go-task) to run operations, not raw `ansible-playbook` or `docker compose`
- Static service config lives in `docker/<stack>/config/<service>/` and is copied to the host's `${CONFIG_DIR}/<service>/` on `up` (overwrites, never deletes). Only commit files the app doesn't write at runtime and that contain no secrets
- Compose files follow the pattern `compose.<stack>.yaml`
- Host vars live in `ansible/inventory/host_vars/<hostname>.sops.yaml`

## Tools

### GitHub

- Always use `gh` CLI for all GitHub operations. Never construct raw API calls.
- For PRs: `gh pr view`, `gh pr diff`, `gh pr comment`
- For issues: `gh issue list`, `gh issue view`
- Never open GitHub browser URLs; use CLI output only

## What NOT to do

- Don't run `git push` without explicit instruction
- Don't open PRs without explicit instruction
- Don't edit files outside the current task scope
