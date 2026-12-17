# polyhost

`polyhost` is a self-hosting template: nginx reverse-proxying to a
[Squidex](https://squidex.io/) headless CMS (backed by MongoDB), plus
separate admin and marketing frontends, all served from local domains via
a devcontainer-based dev environment.

This is an early-stage, open-source **template/scaffold**, not a finished
product. It's meant to be forked and adapted, not run as-is in production.

## Architecture

| Service | Role |
|---|---|
| **nginx** | Reverse proxy and static file server. Serves `frontend/admin` and `frontend/marketing`, terminates TLS, and proxies to Squidex. Config lives in [nginx/](nginx/), mounted read-only into the container. |
| **mongo** (`mongo:6`) | Event store + data store for Squidex. Configured via [env/mongo.env](env/mongo.env). |
| **squidex** (`squidex/squidex:7`) | Headless CMS admin/API, exposed on host port `8376`. Configured via [env/squidex.env](env/squidex.env). Depends on `mongo`. |
| **mailpit** | Local SMTP catcher for dev. Web UI on `:8125`, SMTP on `:1025`. |
| **playwright** | Build-only service behind the `playwright` compose profile, for future browser test automation. |
| **frontend/admin**, **frontend/marketing** | Two separate frontend apps. Currently placeholder `index.html` files — no framework wired up yet. |
| **lib-bash/** | Shared bash function library (one function per file, loaded via [lib-bash/header.sh](lib-bash/header.sh) / [lib-bash/module-loader.sh](lib-bash/module-loader.sh)). |

Dev-only domains used by the stack: `p-admin.local`, `www.p-admin.local`,
`squidex.p-admin.local`, `www.squidex.p-admin.local`, `p-marketing.local`,
`www.p-marketing.local`. They are set in one place,
[.devcontainer/debian/.env](.devcontainer/debian/.env) (`ADMIN_DOMAIN`,
`MARKETING_DOMAIN`), which docker compose and `task startup:bootstrap` both read.
nginx server blocks are `nginx/conf.d/*.conf.template` files rendered by bootstrap.

## Getting started

This project is meant to be opened in the devcontainer defined under
[.devcontainer/debian/](.devcontainer/debian/) (compose project name
`polyhost-debian`). It builds `FROM polyhost-devcontainer:debian-local` —
a base image built *outside* this repo (see
[Dockerfile.polyhost](.devcontainer/debian/Dockerfile.polyhost)) — and mounts
the repo at the same absolute path as on the host (`WORKSPACE_DIR` in
[.devcontainer/debian/.env](.devcontainer/debian/.env), which must match the
folder you open in VS Code).

Bootstrap runs on the **host**, not inside the devcontainer, because it
touches the host's trust store and hosts file. It needs
[mkcert](https://github.com/FiloSottile/mkcert) (Arch: `pacman -S mkcert`,
macOS: `brew install mkcert`, Windows: `choco install mkcert`):

```sh
task            # list available tasks
task startup:bootstrap  # generate dev TLS certs, hosts entries, and render nginx config from templates
```

`task startup:bootstrap` runs [scripts/bootstrap-development.sh](scripts/bootstrap-development.sh),
which:
- installs mkcert's local CA in the system trust store and browser NSS
  databases (`mkcert -install`, asks for sudo once), and issues
  Let's-Encrypt-shaped dev certificates signed by it under
  `development/letsencrypt/live/`,
- adds the dev domains to your hosts file,
- renders nginx config templates from [env/](env/) values.

Restart the browser after the first run so it picks up the new CA. See
[docs/CHANGELOG.md](docs/CHANGELOG.md) for why this uses mkcert instead of
self-signed certs.

Then bring up the stack with `docker compose` using
[.devcontainer/debian/d-c.yml](.devcontainer/debian/d-c.yml).

### root-marker

A [root-marker](root-marker) file at the repo root lets scripts walk
upward from any subdirectory to find the canonical project root. Don't
remove or rename it without updating the scripts that depend on it.

## Configuration

Environment files live under [env/](env/) (git-ignored except for
placeholders like `mongo.env` and `squidex.env`, which ship with dev-only
credentials such as `IDENTITY__ADMINPASSWORD=Admin1234!`). **These
placeholders are for local dev only** — never reuse them for anything
real, and treat any non-dev env file as a secret that must not be
committed.

## Extending this template

This template deliberately stops at infrastructure — nginx, Mongo, Squidex,
TLS, dev domains — and doesn't ship a real API or frontend framework, so
you're not stuck ripping out someone else's stack choice. To add your own:

- **Frontend**: point nginx at your build output. `frontend/admin` and
  `frontend/marketing` are bind-mounted into the nginx container as static
  content (see [.devcontainer/debian/d-c.yml](.devcontainer/debian/d-c.yml));
  drop your build output there, or change the mount to your build directory.
- **Backend/API**: add your service to `docker-compose.yml`, then give it a
  route in [nginx/conf.d/10-admin.conf.template](nginx/conf.d/10-admin.conf.template) —
  there's a commented-out example location block showing the pattern already
  used for proxying to Squidex, plus a rate-limit zone in
  [nginx/includes/rate-limiting.conf](nginx/includes/rate-limiting.conf) ready to
  attach to it.
- **Marketing site routing**: note that unlike `p-admin.local`, there's no
  `nginx/conf.d/*.conf` server block for `p-marketing.local` yet — only the
  compose bind-mount exists. Add one following the same pattern as
  [10-admin.conf.template](nginx/conf.d/10-admin.conf.template) when you're
  ready to serve it.

## Known gaps / in-progress state

This repo is under active development and not internally consistent yet:

- `frontend/admin` and `frontend/marketing` are placeholder pages with no
  build tooling, and only `frontend/admin` has nginx routing so far (see
  above).
- `development/letsencrypt_challenges/` is an empty scaffold
  directory (it holds only `.gitkeep` until the ACME HTTP-01
  flow actually writes challenge files there; dev certs themselves land
  in `development/letsencrypt/live/` via `bootstrap-development.sh`).
- [scripts/initialize-nginx-conf.sh](scripts/initialize-nginx-conf.sh) execs
  `nginx/env-substitution.sh`, which doesn't exist — the real template
  renderer is [lib-bash/env-substitution.sh](lib-bash/env-substitution.sh).
  This script is currently broken; use `bootstrap-development.sh` (which
  calls the real one) instead.
- There is no production cert flow yet (the old, broken `scripts/certs/`
  was removed). nginx already expects Let's Encrypt's layout
  (`/etc/letsencrypt/live/<domain>/fullchain.pem` + `privkey.pem`), so a
  certbot setup can drop in without nginx changes. Dev certs come from
  `bootstrap-development.sh`; re-run it to renew them, and check them with
  `task startup:verify-certs`.
- `nginx/includes/tarpit.conf` and `nginx/includes/security-headers.conf`
  alias suspicious-looking requests to
  `/usr/share/nginx/html/the-forbidden-zone/production.conf` as a decoy —
  but nothing in this repo creates that file, so those locations 404
  instead of serving the decoy until you add one.
- [scripts/backup.sh](scripts/backup.sh) and
  [scripts/preflight-dood.sh](scripts/preflight-dood.sh) are written for a
  *production* deployment — a `docker-compose.yml` at the repo root — that
  this template doesn't ship yet (only the devcontainer compose file
  exists). Both scripts now say so at the top; create that production
  compose file (and adjust the network/volume names they reference) before
  relying on them.
- `nginx/includes/good-guys.conf` / `bad-guys.conf` and
  `nginx/includes/rate-limiting.conf` assume no CDN sits in front of nginx
  (they key off `$remote_addr`/`$binary_remote_addr`). If you do put a CDN
  or another reverse proxy in front, point these at whatever real-IP header
  it sets instead.
- No test suite and no CI configured yet.

Treat [CLAUDE.md](CLAUDE.md) as the fuller architectural notes for AI
coding assistants working in this repo; update both files as real code
lands.

## Conventions

- **Bash** is the primary scripting language ([lib-bash/](lib-bash/),
  [scripts/](scripts/)); one function per file, loaded through a shared
  `header.sh`.
- `.editorconfig`: UTF-8, LF, 2-space indent, trailing whitespace trimmed
  (except `.md`, where trailing spaces are meaningful line breaks).
- `.prettierrc`: 2-space indent, single quotes, semicolons, ES5 trailing
  commas.
- `.gitattributes`: LF line endings generally (forced for `*.sh`), CRLF
  forced for `*.sln`/`*.bat`/`*.cmd`/`*.ics`.

## License

[BSD Zero Clause License](LICENSE) (0BSD) — the least restrictive OSI-approved
license: do anything with this code, including in proprietary projects,
with no attribution or notice-preservation requirement. Chosen deliberately
for a template meant to be forked and adapted with no strings attached.
