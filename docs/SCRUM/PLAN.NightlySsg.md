# PLAN: Natlig SSG af SPA'er med Playwright

Status: udkast, implementeres i hånden som læringsforløb
Dato: 2026-12-14
Forudsætning: [PLAN.SameHostPath.md](PLAN.SameHostPath.md) er færdig

Dette dokument er både en plan og en guide, i samme form som [PLAN.EdgeAndPlatform.md](PLAN.EdgeAndPlatform.md). Lav én fase ad gangen, og commit mellem hver fase.

---

## 1. Hvad og hvorfor

Sites bygges som SPA'er, bl.a. i Elm. En SPA sender en næsten tom `index.html`, og indholdet kommer først, når JavaScript har kørt og hentet data fra Squidex. Det er dårligt for crawlere og for første visning.

**Beslutning:** Hver nat åbner Playwright hver side i en rigtig browser, venter til den er færdig, og gemmer den renderede HTML som statiske filer. Nginx serverer filerne. Når browseren har indlæst siden, starter SPA'en og overtager den.

### 1.1 Hvad hedder det

| Hvornår, og til hvem | Navn |
|---|---|
| Ved build eller på et skema, gemt som filer | **SSG** (static site generation). Det er det, vi laver. |
| Ved request, kun for bots | Dynamic rendering |
| Ved request, til alle, bag en cache | Rendering service (f.eks. Rendertron, prerender.io) |
| Ved request, appen renderer selv på serveren | SSR |

### 1.2 Hvorfor Playwright og ikke et SSG-framework

Et SSG-framework (Astro, Eleventy, elm-pages) laver HTML direkte fra data, uden browser. Det er hurtigere, men låser dig til ét framework. Playwright tager et øjebliksbillede af den færdige side, **uanset** hvilket framework SPA'en er skrevet i. Det passer til en skabelon, der ikke vælger frontend for dig.

### 1.3 Produktionslignende

Jobbet går gennem nginx over rigtig HTTPS, med sikkerheds-headers og rate limiting, ligesom i produktion. Den eneste forskel er, hvem der har udstedt certifikatet: mkcert i dev og Let's Encrypt i produktion.

---

## 2. Begreber du skal have styr på først

### 2.1 Et job, ikke en service

Den nuværende `playwright`-service kører `sleep infinity`. SSG er en opgave, der kører og stopper. Den startes med:

```bash
docker compose -f .devcontainer/debian/d-c.yml run --rm ssg
```

En service med `profiles:` starter ikke med `up`, men `run` på den ved navn virker uden `--profile`.

### 2.2 Hvornår er en SPA "færdig"?

Playwright ved ikke, hvornår din app har hentet sine data. `networkidle` er upålideligt (polling, analytics, websockets). Lad i stedet appen selv sige til. I Elm via en port, når det første indhold er vist:

```js
app.ports.ssgReady.subscribe(() => { document.body.dataset.ready = 'true'; });
```

Scriptet venter på `body[data-ready]`. Det er en lille kontrakt, som hver SPA skal opfylde.

### 2.3 Hvilke sider findes?

Playwright kender ikke dine routes. Læs dem fra `sitemap.xml`. Det giver én kilde til både crawlere og SSG.

### 2.4 Elm overtager den statiske HTML

`<script>`-tagget skal blive i snapshottet, så Elm starter. Så vidt jeg ved læser `Browser.application` den eksisterende `<body>` ind i sin virtuelle DOM og opdaterer kun forskellen. **Test det:** matcher snapshottet ikke det første `view`, flimrer siden.

### 2.5 To trust stores

Chromium og Node stoler på certifikater hvert sit sted:

| Hvem | Hvor | Hvordan |
|---|---|---|
| Node (f.eks. hent `sitemap.xml`) | `NODE_EXTRA_CA_CERTS` | miljøvariabel |
| Chromium | NSS-database i `$HOME/.pki/nssdb` | `certutil` (pakken `libnss3-tools`) |

`NODE_EXTRA_CA_CERTS` alene er ikke nok. Chromium ignorerer den.

### 2.6 Kun det offentlige CA-certifikat

mkcert-CA'en ligger i `$(mkcert -CAROOT)`, på Arch `~/.local/share/mkcert/`. Kun `rootCA.pem` må ind i containeren. **`rootCA-key.pem` må aldrig kopieres.** Med nøglen kan man udstede certifikater, som din host og browser stoler på.

### 2.7 Atomisk udskiftning

Nginx må aldrig servere et halvt skrevet site. `mv` kan ikke erstatte en mappe, der ikke er tom, og `ln -sfn` er to operationer (unlink + symlink). Det atomiske mønster er:

```bash
ln -s "releases/$ts" current.tmp
mv -T current.tmp current     # rename(2), atomisk
```

Symlinket skal være **relativt**, så det også peger rigtigt inde i nginx-containeren.

---

## 3. Mållayout i repoet

```text
docker/
  Dockerfile.ssg          ← playwright-image + libnss3-tools
tools/ssg/
  package.json            ← playwright, samme version som imaget
  ssg.mjs                 ← læs sitemap, render, gem, skift current
  entrypoint.sh           ← trust CA hvis mountet, kør ssg.mjs
ssg/                      ← output, gitignored
  marketing/
    releases/<tidsstempel>/
    current -> releases/<tidsstempel>
development/ca/
  rootCA.pem              ← kopieret af bootstrap, gitignored
```

---

## Fase 0 — Gør CA'en tilgængelig

**Mål:** `development/ca/rootCA.pem` findes og er gitignored.

1. Tilføj til [.gitignore](../../.gitignore), ved siden af `development/letsencrypt/live/`:
   ```gitignore
   development/ca/
   ssg/
   ```
2. Lad [bootstrap-development.sh](../../scripts/bootstrap-development.sh) kopiere certifikatet efter `issue_dev_cert`:
   ```bash
   mkdir -p "$PROJECT_ROOT/development/ca"
   cp "$(mkcert -CAROOT)/rootCA.pem" "$PROJECT_ROOT/development/ca/rootCA.pem"
   ```

**Verificér:**

```bash
openssl x509 -in development/ca/rootCA.pem -noout -subject   # mkcert development CA
ls development/ca/                                           # KUN rootCA.pem
git status --short development/                              # intet
```

---

## Fase 1 — Image og service

**Mål:** `ssg`-servicen kan startes og stoppe igen.

`docker/Dockerfile.ssg`:

```dockerfile
FROM mcr.microsoft.com/playwright:v1.xx.x-noble
RUN apt-get update && apt-get install -y --no-install-recommends libnss3-tools \
 && rm -rf /var/lib/apt/lists/*
```

Erstat `playwright` i [d-c.yml](../../.devcontainer/debian/d-c.yml) med:

```yaml
  ssg:
    build:
      context: ../../docker
      dockerfile: Dockerfile.ssg
    profiles: [ssg]
    volumes:
      - ../..:${WORKSPACE_DIR}
      - ../../development/ca/rootCA.pem:/usr/local/share/ca/rootCA.pem:ro
    working_dir: ${WORKSPACE_DIR}
    networks:
      - internal
    entrypoint: ["bash", "tools/ssg/entrypoint.sh"]
```

Ingen `ports`. Port 6080 var til noVNC og bruges ikke til SSG.

**Læg mærke til:** Imagets version og `playwright` i `tools/ssg/package.json` skal være **præcis** den samme. Ellers leder Playwright efter browsere, der ikke er i imaget.

**Verificér:**

```bash
docker compose -f .devcontainer/debian/d-c.yml run --rm --entrypoint bash ssg -c 'getent hosts p-admin.local'
# nginx' IP på internal-netværket
```

---

## Fase 2 — Stol på CA'en

**Mål:** både Node og Chromium accepterer `https://p-admin.local` uden `ignoreHTTPSErrors`.

`tools/ssg/entrypoint.sh`:

```bash
#!/usr/bin/env bash
set -euo pipefail
ca=/usr/local/share/ca/rootCA.pem

# Only in dev. In production nothing is mounted and Let's Encrypt is trusted already.
if [[ -s "$ca" ]]; then
  export NODE_EXTRA_CA_CERTS="$ca"
  mkdir -p "$HOME/.pki/nssdb"
  certutil -d "sql:$HOME/.pki/nssdb" -N --empty-password 2>/dev/null || true
  certutil -d "sql:$HOME/.pki/nssdb" -A -t "C,," -n polyhost-dev -i "$ca"
fi

cd tools/ssg && npm ci --silent && exec node ssg.mjs "$@"
```

**Læg mærke til:** `-s` tjekker, at filen findes og ikke er tom. Mangler `rootCA.pem` på hosten, opretter Docker en **tom mappe** med det navn (samme fælde som i [PLAN.SameHostPath.md](PLAN.SameHostPath.md)). Kør fase 0 først.

**Forudsig først, test bagefter:** Hvad sker der, hvis du fjerner `certutil`-linjerne, men beholder `NODE_EXTRA_CA_CERTS`? (Svar: hentningen af `sitemap.xml` virker, men `page.goto` fejler med `ERR_CERT_AUTHORITY_INVALID`.)

---

## Fase 3 — Selve SSG-scriptet

**Mål:** én kørsel giver en komplet release i `ssg/marketing/releases/<ts>/`.

`tools/ssg/ssg.mjs` gør i rækkefølge:

1. Kopiér SPA'ens build-output (`index.html`, JS, CSS) til en ny release-mappe. Snapshots peger på de samme assets, så de skal ligge ved siden af.
2. Hent `sitemap.xml` og læs listen af URL'er.
3. For hver URL: `page.goto(url)`, vent på `body[data-ready]`, hent `page.content()`, gem som `<route>/index.html`.
4. **Fejler én side, fejler hele kørslen**, og `current` røres ikke. Hellere gårsdagens site end et halvt.
5. Skift `current` atomisk (afsnit 2.7). Behold de sidste 3 releases, slet resten.

**Den skjulte fælde: render ikke dine egne snapshots.** Hvis nginx allerede serverer `current`, renderer Playwright et snapshot i stedet for den rå SPA. Elm henter godt nok friske data, men fejl i snapshots arver sig videre nat efter nat. Render mod den rå SPA-build. Den nemmeste løsning er et internt hostnavn i nginx, f.eks. `render.p-marketing.local`, som kun findes som alias på `internal`, serverer build-mappen med `try_files $uri /index.html` og proxyer `/cms/` som det rigtige site.

**Verificér:**

```bash
docker compose -f .devcontainer/debian/d-c.yml run --rm ssg
ls -l ssg/marketing/current
grep -c '<main' ssg/marketing/current/index.html   # indhold, ikke en tom <body>
```

---

## Fase 4 — Nginx serverer snapshots

**Mål:** `https://p-marketing.local/om` returnerer den statiske HTML, og ukendte routes falder tilbage til SPA'en.

Mount i nginx-servicen:

```yaml
- ../../ssg/:/usr/share/nginx/ssg:ro
```

Server-blok (der findes endnu ingen for `p-marketing.local`, se README's Known gaps og fase 5 i [PLAN.EdgeAndPlatform.md](PLAN.EdgeAndPlatform.md)):

```nginx
root /usr/share/nginx/ssg/marketing/current;
location / {
    try_files $uri $uri/index.html /index.html;
}
```

**Verificér:**

```bash
curl -s https://p-marketing.local/om | grep -c '<main'   # > 0, uden JavaScript
```

Åbn siden i browseren med JavaScript slået fra. Indholdet skal være der.

---

## Fase 5 — Kør det hver nat

**I dev:** en task i [Taskfile.yml](../../Taskfile.yml), kørt manuelt:

```yaml
ssg:
  desc: Render SPA'er til statisk HTML
  cmds:
    - docker compose -f .devcontainer/debian/d-c.yml run --rm ssg
```

**I produktion:** en systemd-timer på hosten, ikke cron i en container. Den logger til journald, og `Persistent=true` indhenter en kørsel, der blev sprunget over, f.eks. hvis serveren var slukket.

```ini
# /etc/systemd/system/polyhost-ssg.timer
[Timer]
OnCalendar=*-*-* 03:00
Persistent=true

[Install]
WantedBy=timers.target
```

```ini
# /etc/systemd/system/polyhost-ssg.service
[Service]
Type=oneshot
WorkingDirectory=/sti/til/polyhost
ExecStart=/usr/bin/docker compose -f docker-compose.yml run --rm ssg
```

**Læg mærke til:** Der findes endnu ingen produktions-`docker-compose.yml` (se [CLAUDE.md](../../CLAUDE.md)). Denne fase afventer den, eller stacks fra [PLAN.EdgeAndPlatform.md](PLAN.EdgeAndPlatform.md).

---

## Fase 6 — Fejlfinding

| Symptom | Sandsynlig årsag |
|---|---|
| `ERR_CERT_AUTHORITY_INVALID` | CA ikke i NSS-db (fase 2), eller `rootCA.pem` er en tom mappe (fase 0) |
| `Executable doesn't exist` | Playwright-version i `package.json` ≠ imagets version |
| Timeout på `body[data-ready]` | SPA'en kalder ikke `ssgReady`-porten, eller den fik en API-fejl |
| `getaddrinfo ENOTFOUND p-admin.local` | `ssg` er ikke på samme netværk som nginx, eller aliaset mangler |
| Siden flimrer ved indlæsning | Snapshot matcher ikke Elm's første `view` (afsnit 2.4) |
| Gammelt indhold efter kørsel | Kørslen fejlede, og `current` blev bevidst ikke skiftet. Se loggen. |

---

## Hvornår du er færdig

- [ ] `development/ca/rootCA.pem` findes, er gitignored, og `rootCA-key.pem` er ikke kopieret
- [ ] `playwright`-servicen er erstattet af `ssg`, og `docker/Dockerfile.ssg` findes
- [ ] `page.goto('https://p-admin.local')` virker uden `ignoreHTTPSErrors`
- [ ] En kørsel giver en release, og `current` skiftes atomisk
- [ ] En fejlet kørsel efterlader `current` uændret
- [ ] Nginx serverer snapshots, og siden har indhold med JavaScript slået fra
- [ ] `task ssg` findes
- [ ] [CLAUDE.md](../../CLAUDE.md) beskriver `ssg` i stedet for "browser test automation once tests exist"
