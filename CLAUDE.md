# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Project status

This repo is an early-stage scaffold, not a working application yet. There is no git history (`git init` hasn't been run), no README, no Taskfile, no package.json, and no test suite. Most directories (`docs/`, `scripts/`, `nginx/`, `lib-bash/`, `frontend/admin/`, `frontend/marketing/`, `letsencrypt_challenges/`, `env/admin/`, `env/marketing/`) only contain a `.gitkeep` placeholder. Treat this file as describing the *intended* architecture inferred from the devcontainer/compose config, not a built system — update it as real code lands.

## What this is

`polyhost` is a self-hosting platform: nginx reverse-proxying to a Squidex headless CMS (backed by MongoDB) plus separate admin and marketing frontends, all served from `*.polyhost.local` domains in dev.

## Architecture (from `.devcontainer/debian/docker-compose.yml`)

- **nginx** — serves `frontend/admin` as static content and reverse-proxies the internal Docker network. Aliased on the `internal` network as `polyhost.local`, `www.polyhost.local`, `squidex.polyhost.local`, `www.squidex.polyhost.local`. Config comes from `nginx/` (currently empty) mounted read-only to `/etc/nginx`; ACME HTTP-01 challenge files are served from `letsencrypt_challenges/`.
- **mongo** (`mongo:6`) — event store + data store for Squidex, configured via `env/mongo.env`.
- **squidex** (`squidex/squidex:7`) — headless CMS, exposed on host port `8376`, configured via `env/squidex.env` (base URL, allowed identity origins for `polyhost.local`/`p-admin.local`/`p-marketing.local`, admin bootstrap credentials, asset size limits). Depends on `mongo`.
- **mailpit** — local SMTP catcher for dev; web UI on `:8025`, SMTP on `:1025`.
- **playwright** — build-only service behind the `playwright` compose profile, for browser test automation once tests exist.
- **frontend/admin**, **frontend/marketing** — two separate frontend apps (both currently empty scaffolds).
- **lib-bash/** — intended home for a shared bash function library, following the same one-function-per-file / `header.sh` loader pattern used in the sibling `korttilkort.dk/ktk-server` repo (see the workspace-level `CLAUDE.md`). Currently empty.

## `root-marker`

A `root-marker` file at the repo root exists so scripts can walk upward from any subdirectory to find the canonical project root. Do not remove or rename it without updating whatever scripts come to depend on it.

## Dev environment (devcontainer)

- Defined in `.devcontainer/debian/devcontainer.json` + `docker-compose.yml` (compose project name `polyhost-debian`).
- The `dev` service builds `FROM polyhost-devcontainer:debian-local` — a base image built *outside* this repo (see `Dockerfile.debian`) — and mounts the repo at `/xyz`.
- `postCreateCommand` runs `.devcontainer/debian/post-container-install.sh`, which expects three scripts to exist under `scripts/`: `copy-ssh-files.sh`, `remove-userkeychain.sh`, and `install-global-npm-tools.sh`. **`scripts/` is currently empty** — the post-create step will fail with "Script not found" until those are added.
- VS Code extensions configured for the devcontainer point at the intended tooling: `shellcheck`, `bash-ide-vscode`, `bash-debug` (bash is the primary scripting language), `vscode-nginx-conf`, `vscode-yaml`, `vscode-docker`, `markdownlint`, `EditorConfig`, and `task.vscode-task` — the last implies a Taskfile is planned (per the workspace convention of using `task` as the build/dev orchestrator) even though none exists in this repo yet.

## Config conventions already in place

- `.editorconfig` — UTF-8, LF, 2-space indent, trim trailing whitespace (except `.md`, where trailing spaces are meaningful line breaks).
- `.prettierrc` — 2-space indent, single quotes, semicolons, ES5 trailing commas.
- `.gitattributes` — normalizes line endings to LF generally, forces LF specifically for `*.sh`, and forces CRLF for `*.sln`/`*.bat`/`*.cmd`/`*.ics` (some rules, like `*.cs`/`*.elm`, are inherited from a shared template and don't yet apply to any file in this repo).
- `env/mongo.env` / `env/squidex.env` — dev-only credentials (e.g. `IDENTITY__ADMINPASSWORD=Admin1234!`). These are placeholders for local dev; do not reuse them for anything real, and treat any future non-dev env files as secrets that must not be committed.
