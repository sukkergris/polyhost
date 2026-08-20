# PLAN: Add Yarp token-relay proxy in front of Squidex

Status: approved, implementation in progress
Date: 2026-08-20

## Context

The user asked to add Yarp "to handle login" to this template since Squidex is the backend. Peer review surfaced a real tension worth recording: this repo previously had a near-identical Yarp/`SquidexGatewayOptions` setup, but it was dead, unwired code copied from a sibling project — it was deliberately deleted in the last cleanup pass, and `CLAUDE.md` now explicitly warns against reintroducing a prescribed backend framework. Two rounds of clarifying questions resolved what's actually wanted:

- **Not** interactive end-user login (no SSO/OIDC/session cookies — there's no frontend app yet to protect).
- **Not** literally "login" in the CMS-admin sense either — that already works today via Squidex's own built-in identity server at `squidex.p-admin.local`, untouched.
- What's wanted: **Yarp as a machine-to-machine token-relay proxy**. It sits between nginx and Squidex, is the *only* thing holding a Squidex OAuth `client_id`/`client_secret`, exchanges those for an access token via the `client_credentials` grant, caches it, and attaches it as `Authorization: Bearer <token>` on every request it forwards to Squidex's Content API. This means a future frontend/consuming service can read Squidex content through nginx without ever holding Squidex credentials itself.

The user explicitly chose to ship this as a real service (not just document the pattern), accepting that it's a deliberate, narrow exception to "no prescribed backend framework" — scoped only to Squidex auth-relay. The existing, unrelated `/api/` extension point in nginx (for a future backend in whatever framework) stays untouched and framework-agnostic. Supporting evidence this is a natural fit, not scope creep: `.dockerignore` already has a dangling `# Dockerfile.api-cs` comment and ignores `appsettings.*.json` — a leftover sign this project's lineage always assumed a .NET piece would eventually exist here.

## Approach

Add a new root-level `yarp/` directory (sibling to `nginx/`, `lib-bash/`, `frontend/`) containing a minimal ASP.NET Core project using the `Yarp.ReverseProxy` NuGet package, wired into the devcontainer compose stack and nginx.

### 1. `yarp/` project

```text
yarp/
  Yarp.csproj
  Program.cs
  appsettings.json
  Squidex/
    SquidexTokenOptions.cs   # POCO bound from "SquidexAuth" config section
    SquidexTokenClient.cs    # token fetch + in-memory cache
    BearerTokenTransform.cs  # YARP request transform, injects the bearer token
  Dockerfile
  .dockerignore              # bin/, obj/, *.user
```

- **Config style**: hybrid, matching this repo's existing `env.__section__key` convention (`env/squidex.env`'s `IDENTITY__ADMINPASSWORD` style). `appsettings.json` declares the static YARP route/cluster shape (`ReverseProxy:Routes`, `ReverseProxy:Clusters:squidexCluster`, destination defaulting to `http://squidex:5000`). Secrets/env-specific values (client id/secret, identity server URL, scope) come from env vars via a separate `SquidexAuth` config section, loaded through `env_file: env/yarp.env`.
- **`Program.cs`**: minimal-API style — `AddReverseProxy().LoadFromConfig(...)`, register a named `HttpClient` for identity-server calls, bind `SquidexTokenOptions`, register `SquidexTokenClient` as a singleton, add `BearerTokenTransform` to the reverse-proxy pipeline, `app.MapReverseProxy()`. Optional `/health` minimal endpoint for parity with Squidex's own `/healthz` (skip a compose `healthcheck:` block for v1 — the aspnet runtime image doesn't ship `curl`, and adding it is unnecessary weight for a template).
- **`SquidexTokenClient`**: fields for the cached token string, its expiry (`DateTimeOffset`, computed with a ~60s safety margin), and a `SemaphoreSlim` to guard concurrent refreshes. `GetAccessTokenAsync()` returns the cached token if still valid, otherwise POSTs `grant_type=client_credentials&client_id=...&client_secret=...&scope=...` (form-encoded) to `{IdentityServerUrl}/identity-server/connect/token`, parses `{access_token, expires_in}`, updates the cache. Lazy refresh-on-expiry is sufficient for a low-QPS relay — no background timer needed.
- **`BearerTokenTransform`**: a YARP request transform that calls `SquidexTokenClient.GetAccessTokenAsync()` and sets the `Authorization` header on every request forwarded to the `squidexCluster`. This process never touches `squidex.p-admin.local` traffic — that server block proxies straight to Squidex and is untouched.
- **.NET version**: .NET 10 (current LTS). `mcr.microsoft.com/dotnet/sdk:10.0` build stage → `mcr.microsoft.com/dotnet/aspnet:10.0` runtime stage, standard `dotnet restore` / `dotnet publish -c Release` multi-stage Dockerfile.
- Add a `[*.cs]` section to `.editorconfig` (`indent_size = 4`) — this is the first C# in the repo, and 4-space is idiomatic; the blanket 2-space default would otherwise apply.
- Fix the dangling `# Dockerfile.api-cs` comment in root `.dockerignore` to reference `yarp/` instead (or drop the stale comment) — trivial, adjacent cleanup now that real .NET code exists in the repo. Note: the root `.dockerignore` doesn't actually apply to the `yarp` service's own build (its context is `yarp/`, with its own `.dockerignore`), so this is just removing dead documentation, not a functional fix.

### 2. `.devcontainer/debian/docker-compose.yml`

Add alongside `squidex`:

```yaml
  yarp:
    build:
      context: ../../yarp
      dockerfile: Dockerfile
    environment:
      ASPNETCORE_URLS: http://+:8080
    env_file:
      - ../../env/yarp.env
    depends_on:
      - squidex
    networks:
      - internal
    restart: unless-stopped
```

No host `ports:` — only nginx needs to reach it, at `http://yarp:8080` on the `internal` network. No `env/squidex.env` reference needed: Yarp's client credentials are its own, separate from Squidex's server-side admin bootstrap config, matching the existing one-file-per-service convention (`mongo.env`/`squidex.env` aren't shared either).

### 3. `env/yarp.env` (new, committed with placeholder values)

```env
ASPNETCORE_URLS=http://+:8080

SQUIDEXAUTH__IDENTITYSERVERURL=http://squidex:5000
SQUIDEXAUTH__CLIENTID=
SQUIDEXAUTH__CLIENTSECRET=
SQUIDEXAUTH__SCOPE=squidex-api
```

### 4. `scripts/env-init.sh`

Insert a `YARP_ENV` block after the existing `SQUIDEX_ENV` block, following its exact idiom (`if [[ ! -f "${YARP_ENV}" ]]; then ... log::info "Created ..."; else log::info "... already exists, skipping."; fi`), writing the same contents as `env/yarp.env` above.

### 5. `nginx/conf.d/10-p-admin.local.conf`

Change:

```nginx
    set $squidex_upstream "http://squidex:5000";

    location /cms/ {
        ...
        proxy_pass $squidex_upstream;
        ...
    }
```

to:

```nginx
    set $yarp_upstream "http://yarp:8080";

    location /cms/ {
        # Strip the /cms/ prefix so Squidex receives /api/... paths.
        # Proxies through the yarp token-relay service, which attaches a
        # Squidex OAuth bearer token — this path never touches Squidex
        # credentials directly. Using a variable defers DNS resolution to
        # request time via the `resolver` directive, so nginx still starts
        # even if the yarp container isn't up yet.
        rewrite ^/cms/(.*)$ /$1 break;
        proxy_pass $yarp_upstream;
        proxy_http_version 1.1;
        include /etc/nginx/includes/proxy-params.conf;
    }
```

`$squidex_upstream` is only used by this one location in this file, so remove its `set` line entirely here. **Do not touch** `nginx/conf.d/50-squidex.conf` (Squidex's own admin UI, cookie-session login, untouched — constraint from user) or the commented-out `$web_api_upstream`/`/api/` example block a few lines below (unrelated future extension point, must stay as-is).

### 6. Documentation

**README.md**:

- Add a `yarp` row to the Architecture table describing it as the token-relay proxy, configured via `env/yarp.env`, depends on `squidex`.
- New `## Squidex token-relay (yarp)` section (after "Extending this template", before "Known gaps") explaining: what it does and why (nothing downstream of nginx holds Squidex credentials), that it's strictly machine-to-machine (not related to the admin UI's own login), and a **one-time manual setup** subsection: log into `squidex.p-admin.local` with the `env/squidex.env` admin credentials → create/open an app → Settings > Clients → create a client → copy its id/secret into `env/yarp.env` → recreate the `yarp` service.

**CLAUDE.md**:

- Add a paragraph under "Project status" explicitly reconciling this with the existing "no prescribed backend framework" language: frame `yarp/` as a narrow, deliberate exception scoped only to Squidex auth-relay, not a general framework endorsement — the `/api/` extension point remains framework-agnostic for anything else. This is important so a future session doesn't read the "don't reintroduce a specific backend framework" line and either rip out `yarp/` or conclude the rule no longer applies to anything.
- Add `yarp` to the Architecture bullet list alongside the nginx/mongo/squidex bullets.

## Verification

1. `bash scripts/env-init.sh` — confirms the new `YARP_ENV` block is idempotent (no-op since `env/yarp.env` will already be committed).
2. From inside the devcontainer: `docker compose -f .devcontainer/debian/docker-compose.yml up -d --build mongo squidex yarp nginx`.
3. Confirm Squidex is healthy: `docker compose -f .devcontainer/debian/docker-compose.yml ps squidex`.
4. Browse `https://squidex.p-admin.local`, log in with `IDENTITY__ADMINEMAIL`/`IDENTITY__ADMINPASSWORD` from `env/squidex.env`, create an app, add an API client under Settings > Clients, copy its id/secret.
5. Put those into `env/yarp.env` (`SQUIDEXAUTH__CLIENTID`/`SQUIDEXAUTH__CLIENTSECRET`), then `docker compose -f .devcontainer/debian/docker-compose.yml up -d --force-recreate yarp` (force-recreate rather than `restart`, so the new env values are actually picked up).
6. `curl -i https://p-admin.local/cms/apps` — expect `200 OK`, proving Yarp fetched and attached a valid bearer token. `401`/`403` → wrong client id/secret/scope; `502`/`504` → the `yarp` container isn't reachable from nginx.
7. Re-confirm `https://squidex.p-admin.local` admin login still works unaffected, and check `docker compose ... logs nginx` to confirm those requests still hit the `50-squidex.conf` block, not `yarp`.
8. `docker compose -f .devcontainer/debian/docker-compose.yml logs yarp` — no repeated token-fetch errors.

## Critical files

- `yarp/Program.cs`, `yarp/Squidex/SquidexTokenClient.cs`, `yarp/Squidex/SquidexTokenOptions.cs`, `yarp/Squidex/BearerTokenTransform.cs`, `yarp/appsettings.json`, `yarp/Dockerfile`, `yarp/.dockerignore`, `yarp/Yarp.csproj` (new)
- `.devcontainer/debian/docker-compose.yml` (add `yarp` service)
- `nginx/conf.d/10-p-admin.local.conf` (repoint `/cms/`)
- `env/yarp.env` (new)
- `scripts/env-init.sh` (add `YARP_ENV` block)
- `.editorconfig` (add `[*.cs]`)
- `.dockerignore` (fix stale comment)
- `README.md`, `CLAUDE.md` (document the addition and the "narrow exception" reasoning)
