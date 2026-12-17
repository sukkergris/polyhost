# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Project status

This repo is a working devcontainer + docker-compose scaffold, not an early empty stub anymore: git history exists, `README.md`, a `Taskfile.yml`, and a `LICENSE` (0BSD) exist, `nginx/`, `lib-bash/`, and `scripts/` are populated. What's still missing: no package.json/frontend build tooling, no test suite, no CI, and no production `docker-compose.yml` (only the devcontainer one exists — see "Production/self-hosting scripts" below). Update this file as that changes.

`polyhost` is deliberately an **infrastructure-only open-source template** — nginx, Mongo, Squidex, TLS, dev domains — and intentionally does *not* ship a real backend API or a frontend framework, so adopters aren't stuck ripping out someone else's stack choice. See [README.md](README.md)'s "Extending this template" section for the intended extension points (adding a backend service + nginx route, wiring up a real frontend build). Do not reintroduce app-specific business logic (analytics IDs, a specific site's content schema, a specific backend framework) into this repo — a past cleanup pass (see below) deliberately removed exactly that kind of thing.

Note on git history: on 2026-08-20 this repo's git history was rewritten with `git filter-repo` to purge real IP addresses and real Google Tag Manager/Facebook Pixel IDs that had been committed in early nginx config commits. Commits from `a2c2421` ("Add Nginx configuration files...") onward have different hashes than before that rewrite; don't trust old hashes referenced outside this repo.

## What this is

`polyhost` is a self-hosting platform template: nginx reverse-proxying to a Squidex headless CMS (backed by MongoDB) plus separate admin and marketing frontends, all served from `p-admin.local` / `p-marketing.local` domains in dev. Those domains are defined once, as `ADMIN_DOMAIN` / `MARKETING_DOMAIN` in [.devcontainer/debian/.env](.devcontainer/debian/.env) — compose interpolates them (nginx aliases, Squidex URLs) and `bootstrap-development.sh` uses them for certs, hosts entries, and rendering `nginx/conf.d/*.conf.template` (rendered `.conf` files are gitignored). Don't hardcode the domains anywhere else.

## Architecture (from `.devcontainer/debian/d-c.yml`)

- **nginx** — serves `frontend/admin` (and, once routed, `frontend/marketing`) as static content and reverse-proxies the internal Docker network. Aliased on the `internal` network as `p-admin.local`, `www.p-admin.local`, `squidex.p-admin.local`, `www.squidex.p-admin.local`, `p-marketing.local`, `www.p-marketing.local`. Config comes from [nginx/](nginx/) (populated — see below) mounted read-only to `/etc/nginx`; ACME HTTP-01 challenge files are served from `development/letsencrypt_challenges/`.
  - [nginx/conf.d/10-admin.conf.template](nginx/conf.d/10-admin.conf.template) is the main server block: proxies `/cms/` to Squidex, serves `frontend/admin` statically, and has a commented-out example location for adding your own backend/API. There is deliberately no `p-marketing.local` server block yet (see README's Known Gaps).
  - [nginx/conf.d/50-squidex.conf.template](nginx/conf.d/50-squidex.conf.template) proxies `squidex.p-admin.local` straight to Squidex (used for the CMS admin UI, as opposed to the `/cms/` API path on the main site).
  - [nginx/conf.d/00-globals.conf](nginx/conf.d/00-globals.conf) is a catch-all default_server that drops unrecognized `server_name`/SNI-scanning connections.
  - [nginx/includes/](nginx/includes/) holds shared config: `good-guys.conf`/`bad-guys.conf` (IP allow/deny geo maps — ship with placeholder example IPs only, see README), `tarpit.conf`/`security-headers.conf` (decoy responses for scanner traffic — alias a `the-forbidden-zone/production.conf` file this repo doesn't actually provide, so currently 404 instead of serving a decoy), `rate-limiting.conf`, `ssl-params.conf`, `proxy-params.conf`/`proxy-websocket.conf`, `static-assets.conf`, `log-formats.conf`. None of these assume a CDN in front by default (they key off `$remote_addr`/`$binary_remote_addr`); adjust if you put one in front.
- **mongo** (`mongo:6`) — event store + data store for Squidex, configured via `env/mongo.env`.
- **squidex** (`squidex/squidex:7`) — headless CMS, exposed on host port `8376`, configured via `env/squidex.env` (admin bootstrap credentials, asset size limits) plus `URLS__BASEURL`/`IDENTITY__ALLOWEDORIGINS` set from the domain vars in `d-c.yml`. Depends on `mongo`.
- **mailpit** — local SMTP catcher for dev; web UI on `:8125`, SMTP on `:1025`.
- **playwright** — build-only service behind the `playwright` compose profile, for browser test automation once tests exist.
- **frontend/admin**, **frontend/marketing** — two separate frontend apps. Both are currently a single placeholder `index.html` with no build tooling/framework — intentional, see "Project status" above.
- **lib-bash/** — shared bash function library, one function per file, loaded via [lib-bash/header.sh](lib-bash/header.sh) → [lib-bash/root-loader.sh](lib-bash/root-loader.sh) (finds the repo root via `root-marker`) → [lib-bash/module-loader.sh](lib-bash/module-loader.sh) (`load_module "name"` sources `lib-bash/name.sh`). Populated: `certs/` (`create_dummy_cert` for nginx's catch-all, `issue_dev_cert` which wraps mkcert — used by `bootstrap-development.sh`), `env-substitution.sh` (renders `${VAR}`-style templates against `env/*.env` values — this is the *real* template renderer; don't confuse it with the broken `scripts/initialize-nginx-conf.sh`, see README), `error-handling.sh`, `helpers.sh`, `logging.sh` (`log::info`/`log::ok`/`log::error` etc.), `os-detection.sh`, `utilities.sh`.
- **scripts/** — general-purpose bash scripts (bootstrap, env init, backup, dev cert verification, host server install). See "Production/self-hosting scripts" below for the ones that assume infrastructure this template doesn't fully provide yet. This is a *different* directory from `.devcontainer/scripts/` (see next section) — don't conflate the two.

### Production/self-hosting scripts

Several scripts under `scripts/` are written for a production deployment this template doesn't fully ship yet:

- [scripts/backup.sh](scripts/backup.sh) and [scripts/preflight-dood.sh](scripts/preflight-dood.sh) assume a production `docker-compose.yml` at the repo root (only `.devcontainer/debian/d-c.yml`, for local dev, exists). Both scripts say so at the top now.
- [scripts/server-install/](scripts/server-install/) (`server-install.sh`, `host-server-install.sh`, `host-server-replica-install.sh`) is a host-provisioning flow gated on `HOST_ENVIRONMENT` in `env/app.env`, for installing this stack on a bare server.
- There is no production cert script. nginx reads `/etc/letsencrypt/live/<domain>/{fullchain,privkey}.pem` in both dev and prod: in dev that's mkcert certs from `development/letsencrypt/` (checked by `task startup:verify-certs`), on a server it's meant to be certbot's output. Don't reintroduce per-domain `<domain>.crt`/`.key` files or self-signed leaf certs.

Don't assume these are wired up and tested end-to-end — treat them as a starting point for standing up a real deployment, not a verified path.

## `root-marker`

A `root-marker` file at the repo root exists so scripts can walk upward from any subdirectory to find the canonical project root (see `lib-bash/root-loader.sh`). Do not remove or rename it without updating whatever scripts come to depend on it.

## Dev environment (devcontainer)

- Defined in `.devcontainer/debian/devcontainer.json` + `docker-compose.yml` (compose project name `polyhost-debian`).
- The `dev` service builds `FROM polyhost-devcontainer:debian-local` — a base image built *outside* this repo (see `Dockerfile.polyhost`) — and mounts the repo at the *same absolute path* as on the host (`WORKSPACE_DIR` in [.devcontainer/debian/.env](.devcontainer/debian/.env), which must match the folder opened in VS Code). That's required by `docker-outside-of-docker`: compose resolves relative bind-mount paths inside the container but the host's daemon mounts them, so the paths must be identical on both sides. Don't go back to a fixed path like `/xyz` — see [docs/SCRUM/PLAN.SameHostPath.md](docs/SCRUM/PLAN.SameHostPath.md).
- `postCreateCommand` runs `.devcontainer/scripts/post-create.sh` (git safe.directory, GitHub host key, `install-global-npm-tools.sh`). The container runs as `container-user` (UID 1000); SSH goes through VS Code's forwarded agent.
- A [Taskfile.yml](Taskfile.yml) (includes [Taskfile.Startup.yml](Taskfile.Startup.yml)) is the task orchestrator, matching the workspace convention of using `task`. Run bare `task` to list tasks. `task startup:bootstrap` runs [scripts/bootstrap-development.sh](scripts/bootstrap-development.sh), which must run on the host (not in the devcontainer) and generates mkcert-signed dev certs under `development/letsencrypt/live/` (don't go back to self-signed leaf certs — browsers never trust them, see [docs/CHANGELOG.md](docs/CHANGELOG.md)), adds dev domains to your hosts file, and renders nginx config templates from `env/` values via `lib-bash/env-substitution.sh`.
- VS Code extensions configured for the devcontainer: `shellcheck`, `bash-ide-vscode`, `bash-debug` (bash is the primary scripting language), `vscode-nginx-conf`, `vscode-yaml`, `vscode-docker`, `markdownlint`, `EditorConfig`, `task.vscode-task`.

## Config conventions already in place

- `.editorconfig` — UTF-8, LF, 2-space indent, trim trailing whitespace (except `.md`, where trailing spaces are meaningful line breaks).
- `.prettierrc` — 2-space indent, single quotes, semicolons, ES5 trailing commas.
- `.gitattributes` — normalizes line endings to LF generally, forces LF specifically for `*.sh`, and forces CRLF for `*.sln`/`*.bat`/`*.cmd`/`*.ics` (some rules, like `*.cs`/`*.elm`, are inherited from a shared template and don't yet apply to any file in this repo).
- `env/mongo.env` / `env/squidex.env` — dev-only credentials (e.g. `IDENTITY__ADMINPASSWORD=Admin1234!`). These are placeholders for local dev; do not reuse them for anything real, and treat any future non-dev env files as secrets that must not be committed.
- Licensed under [0BSD](LICENSE) — the least restrictive OSI-approved license (no attribution/notice-preservation requirement). Copyright holder is currently the repo's git author (Theodor Heiselberg); update the `LICENSE` file if that should instead be an employer or organization.

For the full list of known gaps/rough edges (broken scripts, missing nginx routes, etc.), see README.md's "Known gaps / in-progress state" rather than duplicating that list here — keep it in one place and update it as things get fixed.
