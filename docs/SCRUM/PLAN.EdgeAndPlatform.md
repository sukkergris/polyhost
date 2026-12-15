# PLAN: Kør kundens stack som i produktion, med edge og platform som lokale kopier

Status: udkast, implementeres i hånden som læringsforløb
Dato: 2026-12-09, revideret 2026-12-15

Dette dokument er både en plan og en guide. Hver fase har et **mål**, **hvad du gør**, **hvordan du verificerer det** og **hvad du skal lægge mærke til**. Lav én fase ad gangen, og commit mellem hver fase. Så kan du altid gå et skridt tilbage.

---

## 1. Hvorfor? Og hvor passer polyhost ind?

Der er to repoer med hver sin rolle:

- **polyhost-server** er hosten. Den kører alt hos én udbyder, side om side: flere kunders systemer, Bitwarden, mail og så videre. Formålet er blandt andet at hoste **billigere** ved at dele det, der er dyrt.
- **polyhost** (dette repo) er en **skabelon for én kundes stack**. Hver kunde eller hvert projekt får sin egen kopi. Inde i en stack ligger subsites som mapper under `frontend/` (`admin/`, `marketing/`, senere f.eks. `blog/`), fordi de minder om hinanden og hører til samme kunde.

Du vil udvikle her, så det ligner produktion. Derfor skal dette repo indeholde **lokale kopier** af det, polyhost-server leverer, og kundens stack skal tale med dem på præcis samme måde, som den vil gøre i produktion.

```text
polyhost-server (i produktion)          polyhost (dette repo, i dev)
──────────────────────────────          ────────────────────────────
edge      fælles for alle               stacks/edge/      lokal kopi
platform  fælles for alle               stacks/platform/  lokal kopi
kunde-a   ◄──── kopi af skabelonen ──── stacks/site/      DET, skabelonen leverer
kunde-b
bitwarden, mail …
```

Sådan ser det ud, når det kører:

```text
                         internet / browser
                                 │ 80/443
              ┌──────────────────▼──────────────────┐
              │ edge (fælles)                       │  porte, TLS, routing efter domæne,
              │ nginx                               │  sikkerhed (geo, tarpit, rate limit)
              └──────┬────────────────────┬─────────┘
          netværk: polyhost-edge (external, fælles for hele hosten)
      ┌──────────────┼────────────────────┼────────────────────┐
┌─────▼───────────┐ ┌▼──────────────────┐ ┌▼─────────────┐
│ platform        │ │ site (kunde-a)    │ │ kunde-b, …   │
│ squidex ──┐     │ │ web: nginx        │ └──────────────┘
│  (én app  │     │ │  frontend/admin   │
│  per kunde)     │ │  frontend/marketing
│ mongo ◄───┘     │ │  /cms/ ──► platform-squidex
│ (kun platform-  │ └───────────────────┘
│  netværk)       │
│ mailpit (dev)   │
└─────────────────┘
```

**Kerneregel:** En service kommer kun på `polyhost-edge`, hvis en anden stack skal kunne nå den. Alt andet bliver på sin egen stacks private netværk.

### 1.1 Hvorfor dele platform?

Squidex (.NET) og Mongo bruger hver typisk flere hundrede MB RAM, selv når der ikke sker noget. Med ti kunder og en platform per kunde har du ti kopier af det tungeste i hele opsætningen. Squidex er bygget til at have flere kunder i én installation: én instans kan have mange **apps**, og hver app har sine egne schemas, indhold, assets, klienter og roller.

Kundens egen web-nginx er derimod næsten gratis (få MB RAM). Den holder vi per kunde, fordi den gør stacken selvstændig: et nyt subsite er en ændring inde i kundens stack, og den fælles edge skal aldrig have adgang til filer fra kundens repo.

Prisen for at dele platform:

- En opgradering af Squidex rammer alle kunder på én gang.
- Er platform nede, er CMS'et nede for alle. De statiske sites virker stadig, takket være variabel-upstreams (fase 3).
- Kunderne er adskilt af Squidex' apps og roller, ikke af netværk.
- Backup og gendannelse sker per app i Squidex, ikke per Mongo-volume.
- Squidex skal kende alle kunders domæner (CORS, `IDENTITY__ALLOWEDORIGINS`). Det er platform-konfiguration i polyhost-server, ikke noget den enkelte stack styrer.

### 1.2 Kontrakten mellem kundens stack og hosten

Det her er det vigtigste afsnit. Alt, hvad du bygger, skal overholde det, for så virker stacken også i polyhost-server.

**Kundens stack leverer:**

- Præcis én service på `polyhost-edge`, med aliaset `${STACK_NAME}-web`
- HTTP på port 80. TLS hører til edge.
- Routing efter `Host`-headeren: ét `server`-blok per subsite-domæne
- Ingen `ports:`. Kun edge åbner porte mod omverdenen.

**Hosten (edge og platform) leverer:**

- TLS, certifikater, sikkerhed (geo, tarpit, rate limit) og ét `server`-blok per kundedomæne, der sender trafikken videre til `${STACK_NAME}-web:80`
- Headerne `Host`, `X-Forwarded-Proto` og `X-Forwarded-For`
- Squidex på `platform-squidex:5000`, med én app per kunde

---

## 2. Begreber du skal have styr på først

Læs dette afsnit grundigt. Alle fejl senere kan spores tilbage hertil.

### 2.1 Compose-projekt

Hver `docker compose`-kørsel hører til et **projekt** (topniveau `name:` eller `-p`). Projektnavnet bliver brugt som præfiks på containere, netværk og volumes, *medmindre* du selv sætter `name:` på dem. To kørsler med samme projektnavn ser hinandens containere og "rydder op" i dem (`--remove-orphans`, advarsler om orphan containers).

### 2.2 Netværk og Docker-DNS

Docker har en indbygget DNS-server på `127.0.0.11` (din nginx bruger den allerede, se [http-globals.conf:2](../../nginx/includes/http-globals.conf)). På hvert netværk, en container er tilmeldt, kan den slås op på:

- sit **service-navn** (`squidex`). Det sker automatisk, også uden aliases.
- sit **containernavn** (`polyhost-debian-squidex-1`)
- alle **aliases**, der er sat for *det* netværk

Aliases gælder kun for det netværk, de er defineret på. Det er pointen: du kan give en service et kort internt navn på sin egen stacks netværk og et unikt, "offentligt" navn på det fælles netværk.

**Fælden:** Har to stacks en service med samme navn (f.eks. `web`) på `polyhost-edge`, svarer Docker-DNS med *begge* IP-adresser. nginx rammer så den ene eller den anden. Cirka halvdelen af dine requests får 200 OK med indhold fra den forkerte stack. Det er værre end en fejl, fordi det ligner tilfældigheder. Derfor er konventionen: **alias på edge = `<stack>-<service>`**, og for kundens stack er stack-navnet en variabel (`STACK_NAME`), så to kopier af skabelonen aldrig får samme alias.

### 2.3 External networks

```yaml
networks:
  edge:
    name: polyhost-edge
    external: true
```

`external: true` betyder: "Compose må ikke oprette eller slette dette netværk, det skal findes i forvejen". Derfor kan flere uafhængige projekter dele det. Nøglen (`edge`) er det navn, du bruger lokalt i filen. `name:` er det rigtige navn i Docker.

### 2.4 `include:` kontra flere `-f`-filer

Der er to måder at kombinere compose-filer på, og de opfører sig meget forskelligt:

| | `-f a.yml -f b.yml` (eller en liste i `dockerComposeFile`) | `include:` (Compose 2.20+) |
| --- | --- | --- |
| Semantik | *merge*: senere filer overskriver felter | *import*: hver fil er sin egen model |
| Relative stier | løses i forhold til den **første** fil | løses i forhold til den **inkluderede** fil |
| Egnet til | overrides (dev vs. prod af samme stack) | at samle uafhængige stacks |

Vi bruger `include:`, fordi `stacks/site/compose.yml` skal kunne køre alene i polyhost-server med sine egne relative stier og samtidig kunne trækkes ind i dev.

Relative stier regnes altid ud fra **den mappe, compose-filen ligger i**. `stacks/site/` ligger to niveauer under roden, så `../../frontend/admin` er rigtigt. Lægger du en compose-fil et niveau dybere, skal der et `../` mere til.

### 2.5 Docker-outside-of-docker: hvis stier

Din devcontainer bruger featuren `docker-outside-of-docker`. Det betyder, at `docker`-kommandoen i devcontaineren taler med **hostens** Docker-daemon. Bind mounts bliver derfor løst på **hosten**, ikke i devcontaineren.

Det er løst ved, at repoet er mountet på **samme absolutte sti** i devcontaineren som på hosten (`WORKSPACE_DIR` i [.env](../../.devcontainer/debian/.env)). Se [PLAN.SameHostPath.md](PLAN.SameHostPath.md) for baggrunden.

- `../../nginx` i en compose-fil giver `/home/theodor/Code/polyhost/polyhost/nginx`, uanset om compose kører på hosten eller i devcontaineren. Den sti findes på hosten. ✅
- Du kan derfor køre `docker compose -f stacks/edge/compose.yml up` direkte inde fra devcontaineren.

To ting skal du stadig passe på:

- **Absolutte stier i `.env` er altid hostens stier.** Brug relative stier i compose-filer, hvor du kan.
- **Kør ikke `up` på hele `d-c.yml` inde fra devcontaineren.** Den indeholder også `dev`, altså den container, du sidder i. Navngiv den service, du vil starte (`up -d nginx`).

### 2.6 Dit vigtigste værktøj: `docker compose config`

```bash
docker compose -f .devcontainer/debian/d-c.yml config
```

Den kommando udskriver den endelige, flettede model: alle variabler er indsat, alle stier er absolutte og alle includes er foldet ud. Kør den efter **hver** ændring, før du starter noget. Næsten alle fejl i denne guide kan ses her, før de bliver til en container, der ikke virker.

### 2.7 Dit næstvigtigste værktøj: en curl på edge-netværket

Indtil fase 5 er din devcontainer ikke på `polyhost-edge`. For at se det, nginx ser, kan du starte en engangscontainer på netværket:

```bash
edge-curl() { docker run --rm --network polyhost-edge curlimages/curl -s "$@"; }

edge-curl http://platform-squidex:5000/healthz
edge-curl -H 'Host: p-admin.local' http://demo-web/
```

Og til DNS: `docker run --rm --network polyhost-edge busybox nslookup platform-squidex`. Brug de to, før du begynder at gætte.

---

## 3. Mållayout i repoet

```text
stacks/
  edge/
    compose.yml          ← lokal kopi af polyhost-server's edge (nginx)
  platform/
    compose.yml          ← lokal kopi af polyhost-server's platform (mongo, squidex, mailpit)
  site/
    compose.yml          ← kundens stack: web (nginx). Det, skabelonen leverer.
    compose.dev.yml      ← kun dev: bind mounts ovenpå, så du kan rette live (fase 7)
build/
  compose.yml            ← bygger ${STACK_NAME}-web og lægger det på Docker Hub (fase 7)
  web.Dockerfile         ← multi-stage: ét stage per subsite → nginx med alle subsites
nginx/
  edge/                  ← konfiguration til edge: TLS, sikkerhed, ét server-blok per domæne
    nginx.conf, conf.d/, includes/, ssl/, mime.types …
  web/                   ← konfiguration til kundens web: subsites, /cms/
    nginx.conf, conf.d/, includes/, mime.types
env/                     ← bliver hvor den er
frontend/                ← bliver hvor den er, én mappe per subsite
.devcontainer/debian/
  d-c.yml                ← dev + playwright + include af de tre stacks
  .env                   ← stadig eneste kilde til domæner og STACK_NAME
```

`d-c.yml` forsvinder ikke. Det er stadig den fil, VS Code starter. Den holder bare op med selv at *definere* nginx, mongo, squidex og mailpit og *henter* dem i stedet fra `stacks/` (fase 5).

---

## Fase 0 — Tag et øjebliksbillede

**Mål:** at vide, hvordan "virker" ser ud, før du ændrer noget.

```bash
mkdir -p development/snapshots
docker compose -f .devcontainer/debian/d-c.yml config > development/snapshots/before.yml
docker network ls > development/snapshots/networks-before.txt
docker volume ls | grep polyhost > development/snapshots/volumes-before.txt
curl -kI https://p-admin.local          | tee development/snapshots/curl-admin-before.txt
curl -kI https://squidex.p-admin.local  | tee development/snapshots/curl-squidex-before.txt
```

Efter fase 5 skal de samme `curl`-kald give samme svar.

**Hvorfor ikke `/tmp`?** Inde i devcontaineren forsvinder `/tmp`, når du laver rebuild i fase 5, og det er netop dér, du skal diffe mod øjebliksbilledet. `development/snapshots/` ligger i repoet, som er mountet fra hosten, så filerne overlever. Mappen står i `.gitignore`.

**Læg mærke til:** Volumes som `polyhost-dev-mongo-data` har et eksplicit `name:` i [d-c.yml](../../.devcontainer/debian/d-c.yml). Det er derfor, dine data overlever, når services flytter til et andet projekt. **Behold de navne præcis som de er.** Hvis du omdøber dem, starter Mongo med en tom database (de gamle data findes stadig, men du ser dem ikke).

---

## Fase 1 — Opret det fælles netværk

**Mål:** `polyhost-edge` findes, før noget compose-projekt starter.

Netværket skal findes, *før* VS Code kører `docker compose up`. Det klarer `initializeCommand` i [devcontainer.json](../../.devcontainer/debian/devcontainer.json), som kører på hosten, før compose starter:

```jsonc
"initializeCommand": "docker network inspect polyhost-edge >/dev/null 2>&1 || docker network create polyhost-edge",
```

Tilføj gerne den samme kommando som en task i [Taskfile.yml](../../Taskfile.yml) (f.eks. `network:edge`). I polyhost-server er det hosten, der opretter netværket, men i dev er det dit ansvar.

Tilføj også stack-navnet i [.env](../../.devcontainer/debian/.env):

```env
# Unikt navn for denne kundes stack. Bliver til aliaset ${STACK_NAME}-web på
# polyhost-edge, så det skal være unikt på hele hosten. Ret det i hver kopi.
STACK_NAME=demo
```

**Verificér:**

```bash
docker network inspect polyhost-edge --format '{{.Name}} {{.Driver}}'
# polyhost-edge bridge
```

**Forudsig først, test bagefter:** Hvad sker der, hvis du sletter netværket og kører `docker compose up` på en stack, der har det som `external`? (Svar: Compose stopper med en fejl om, at netværket ikke findes. Det er en *god* fejl, fordi den er tydelig.)

---

## Fase 2 — Platform: lokal kopi af polyhost-server's platform

**Mål:** mongo, squidex og mailpit kører i deres egen stack. Mongo kan kun nås inde fra platform, og squidex kan nås som `platform-squidex` på edge.

Opret `stacks/platform/compose.yml`. Kopiér `mongo`, `squidex` og `mailpit` fra `d-c.yml`. Begge filer ligger to niveauer under roden, så `../../env/mongo.env` virker uændret. Tjek det alligevel med `config`.

Skitse (kun de dele, der ændrer sig):

```yaml
# Lokal kopi af platform i polyhost-server. Hører ikke til kundens stack.
name: polyhost-platform

services:
  mongo:
    # ... som før ...
    networks:
      - default            # KUN platformens eget netværk

  squidex:
    # ... som før ...
    networks:
      default: {}          # så den kan nå mongo
      edge:
        aliases:
          - platform-squidex   # unikt navn på det fælles netværk

  mailpit:
    # ... som før ... (kun dev: i produktion bruger stacken polyhost-server's mail)
    networks:
      - default

networks:
  edge:
    name: polyhost-edge
    external: true

volumes:
  polyhost-dev-mongo-data:
    name: polyhost-dev-mongo-data        # SAMME navn som før
  polyhost-dev-squidex-assets:
    name: polyhost-dev-squidex-assets
  polyhost-dev-data:
    name: polyhost-dev-data
```

Fjern de tre services fra `d-c.yml` (endnu ikke `include` dem, det kommer i fase 5).

**Rækkefølgen er vigtig, når du starter platform første gang:**

```bash
# 1. Stop og fjern de gamle containere. At slette dem fra d-c.yml stopper dem ikke!
docker rm -f polyhost-debian-mongo-1 polyhost-debian-squidex-1 polyhost-debian-mailpit-1

# 2. Start platform alene, med domænerne fra dev-.env
docker compose -f stacks/platform/compose.yml --env-file .devcontainer/debian/.env up -d
```

Springer du trin 1 over, kører der to Mongo-containere på samme volume, og du får en konflikt på port 8376.

**Hvorfor skal squidex på edge?** Fordi kundens web-nginx sender `/cms/` videre til den, og edge sender Squidex' egen admin-UI videre til den. Squidex kalder desuden sin egen `URLS__BASEURL` (`https://squidex.p-admin.local`) fra sin egen container under login. For at det virker, skal navnet slås op til edge-nginx, og det sker via edge-nginx' aliases (fase 4).

**Én app per kunde:** Opret en app i Squidex med navnet fra `STACK_NAME` (`demo`). Det er sådan, kunderne er adskilt i den fælles platform. Har du allerede en app med indhold i det volume, så notér, hvad den hedder, og beslut, om den skal omdøbes eller være kundens app.

**Verificér:**

```bash
docker compose -f stacks/platform/compose.yml --env-file .devcontainer/debian/.env config | grep -A3 BASEURL
# domænet skal være indsat, ikke tomt
edge-curl http://platform-squidex:5000/healthz        # se 2.7
docker run --rm --network polyhost-edge busybox nslookup mongo
# skal FEJLE: mongo må ikke kunne findes fra edge
```

**Læg mærke til:**

- Bliver `${ADMIN_DOMAIN}` tomt i `config` uden `--env-file`? Det sker, fordi Compose kun læser `.env` fra projektets egen mappe (`stacks/platform/`), ikke fra `.devcontainer/debian/.env`. Løsningen i dev kommer i fase 5 (`env_file` på `include`).
- I dag ligger `mailpit` på et andet netværk (`default`) end `squidex` (`internal`), så de kan ikke nå hinanden. Med skitsen her kommer begge på platformens `default`, så det bliver rettet af sig selv.
- **Mellemtilstand:** Den gamle nginx i `d-c.yml` kan ikke længere nå `squidex`, så `/cms/` giver 502, indtil fase 4 er færdig. Det er forventet. Lav ikke rebuild i VS Code mellem fase 2 og fase 5, for så mangler du services.

---

## Fase 3 — Kundens stack: `site` med sin egen web-nginx

**Mål:** kundens stack kører som én service, `${STACK_NAME}-web`, der serverer alle subsites over HTTP og sender `/cms/` videre til `platform-squidex`. Det er præcis det, kontrakten i 1.2 kræver.

### 3.1 Del nginx-konfigurationen

I dag blander `nginx/` to ting: edge-ting (TLS, geo, tarpit, rate limit, catch-all) og kunde-ting (statiske filer, `/cms/`). Del den i to:

```bash
mkdir -p nginx/edge nginx/web/conf.d nginx/web/includes
git mv nginx/nginx.conf nginx/mime.types nginx/conf.d nginx/includes nginx/ssl \
       nginx/fastcgi_params nginx/scgi_params nginx/uwsgi_params nginx/edge/
```

Alt eksisterende bliver altså edge-konfiguration. `nginx/web/` bygger du op fra bunden, så den kun indeholder det, kundens stack har brug for:

- `nginx/web/nginx.conf`: kopi af edge-udgaven, men uden geo, tarpit og rate limit. Behold `resolver 127.0.0.11 valid=10s ipv6=off;`, for uden den virker variabel-upstreams ikke.
- `nginx/web/mime.types`: kopi
- `nginx/web/includes/static-assets.conf`: kopi
- `nginx/web/includes/proxy-params.conf`: **ikke** en kopi, se 3.3
- `nginx/web/conf.d/10-admin.conf.template` og `20-marketing.conf.template`: ét server-blok per subsite

### 3.2 Et server-blok per subsite

```nginx
# Subsite: admin. TLS hører til edge, så her er kun HTTP.
server {
    listen 80;
    server_name ${ADMIN_DOMAIN} www.${ADMIN_DOMAIN};

    set $squidex_upstream "http://platform-squidex:5000";

    location /cms/ {
        rewrite ^/cms/(.*)$ /$1 break;
        proxy_pass $squidex_upstream;
        proxy_http_version 1.1;
        include /etc/nginx/includes/proxy-params.conf;
    }

    include /etc/nginx/includes/static-assets.conf;

    location / {
        root /usr/share/nginx/html/admin;
        try_files $uri $uri/ /index.html;
    }
}
```

Marketing er det samme med `${MARKETING_DOMAIN}` og `root /usr/share/nginx/html/marketing`. Fordi web vælger subsite efter `Host`-headeren, er et nyt subsite bare et nyt server-blok og en ny mappe (fase 6).

**Hvorfor variabel-upstream?** Med `proxy_pass http://platform-squidex:5000;` slår nginx navnet op **én gang** ved opstart. Findes navnet ikke, nægter nginx at starte (`host not found in upstream`). Og IP-adressen bliver husket for altid, så genstarter squidex med en ny IP, får du 502, indtil du laver reload. Med `set $x ...; proxy_pass $x;` sker opslaget ved hvert request via `resolver`, og svaret bliver husket i 10 sekunder (`valid=10s`). Er platform nede, får kun `/cms/` 502, mens resten virker. **Brug det mønster til alle upstreams.**

En bivirkning af variabel-mønstret: `proxy_pass $var` med en URI-del opfører sig anderledes end en fast `proxy_pass`. Derfor bruger `/cms/` `rewrite ... break` i stedet for en afsluttende `/`. Bevar det mønster.

### 3.3 Fælden med to proxy-lag: headers

Edge's [proxy-params.conf](../../nginx/includes/proxy-params.conf) bruger `$scheme` og `$remote_addr`. Inde i web er de forkerte: `$scheme` er `http`, fordi TLS sluttede i edge, og `$remote_addr` er edge's IP, ikke browserens. Web skal i stedet sende de headers videre, som edge satte:

```nginx
# nginx/web/includes/proxy-params.conf
proxy_set_header Host              $host;
proxy_set_header X-Forwarded-Proto $http_x_forwarded_proto;
proxy_set_header X-Forwarded-For   $proxy_add_x_forwarded_for;
proxy_set_header X-Forwarded-Host  $http_x_forwarded_host;
```

Ellers tror Squidex, at kaldet kom over HTTP, og laver links og redirects med `http://`.

Det samme gælder logning: web ser altid edge som klient. Sikkerhed baseret på IP (geo, rate limit) hører derfor til edge, ikke til web.

### 3.4 Compose

`stacks/site/compose.yml`:

```yaml
# Kundens stack. Det er den fil, polyhost-server kører for hver kunde.
name: ${STACK_NAME:?Set STACK_NAME}

services:
  web:
    image: nginx:1.31.0-alpine-slim
    pull_policy: missing
    volumes:
      - ../../nginx/web/:/etc/nginx:ro
      - ../../frontend/:/usr/share/nginx/html:ro
    networks:
      edge:
        aliases:
          - ${STACK_NAME:?Set STACK_NAME}-web
    restart: unless-stopped
    # Ingen ports: — kun edge åbner porte.

networks:
  edge:
    name: polyhost-edge
    external: true
```

Bemærk, at hele `frontend/` er mountet. Så kræver et nyt subsite ingen ændring i compose.

Bind mounts fra repoet er en mellemstation. polyhost-server skal køre et image, ikke filer fra et repo. I fase 7 bliver `web` bygget som image, og bind mounts flytter til en dev-fil.

Generér konfigurationen (`task startup:bootstrap` på hosten). [env-substitution.sh](../../lib-bash/env-substitution.sh) finder alle `*.template` under `nginx/` rekursivt, så `nginx/web/conf.d/` kommer med af sig selv. Start så kun site:

```bash
docker compose -f stacks/site/compose.yml --env-file .devcontainer/debian/.env up -d
```

**Verificér:**

```bash
docker compose -f stacks/site/compose.yml --env-file .devcontainer/debian/.env exec web nginx -t
edge-curl -H 'Host: p-admin.local'     http://demo-web/          # admin index.html
edge-curl -H 'Host: p-marketing.local' http://demo-web/          # marketing index.html
edge-curl -H 'Host: p-admin.local'     http://demo-web/cms/healthz
```

**Forudsig først, test bagefter:**

1. Virker `${STACK_NAME}` i topniveau `name:`? Kør `config`, og se, hvad projektet hedder. Virker det ikke i din Compose-version, så brug `-p` på kommandolinjen i stedet. Skriv svaret her.
2. Hvad svarer `edge-curl -H 'Host: ukendt.local' http://demo-web/`? nginx vælger det *første* server-blok, når intet matcher. Er det det, du vil have? (Edge's catch-all i `00-globals.conf` gør, at det ikke sker i praksis, men web ved det ikke.)

---

## Fase 4 — Edge: lokal kopi af polyhost-server's edge

**Mål:** edge-nginx er den eneste med porte mod omverdenen. Den laver TLS og sikkerhed og sender hvert domæne videre til den rigtige stack. Den har **ingen** adgang til `frontend/`.

### 4.1 Compose

`stacks/edge/compose.yml`:

```yaml
# Lokal kopi af edge i polyhost-server. Hører ikke til kundens stack.
name: polyhost-edge

services:
  nginx:
    image: nginx:1.31.0-alpine-slim
    pull_policy: missing
    volumes:
      - ../../nginx/edge/:/etc/nginx:ro
      - ../../development/letsencrypt_challenges/:/var/www/letsencrypt_challenges
      - ../../development/letsencrypt/:/etc/letsencrypt:ro
    networks:
      edge:
        aliases:
          - ${ADMIN_DOMAIN}
          - www.${ADMIN_DOMAIN}
          - ${MARKETING_DOMAIN}
          - www.${MARKETING_DOMAIN}
          - ${SQUIDEX_DOMAIN}
    ports:
      - "80:80"
      - "443:443"
    restart: unless-stopped

networks:
  edge:
    name: polyhost-edge
    external: true
```

Aliaserne er der, så containere på edge (squidex under login, playwright, din devcontainer efter fase 5) slår domænerne op til edge-nginx, ligesom browseren gør via hosts-filen.

### 4.2 Squidex får sit eget domæne

Squidex er nu fælles for alle kunder. Så giver det ikke mening, at dens adresse er et underdomæne af én kundes domæne. Tilføj i [.env](../../.devcontainer/debian/.env):

```env
# Platform-domæne til Squidex' admin-UI. I produktion er det polyhost-server's, ikke kundens.
SQUIDEX_DOMAIN=squidex.p-admin.local
```

Værdien er den samme som før, så du ikke skal skifte cert eller hosts-fil nu. Men alle steder, der i dag skriver `squidex.${ADMIN_DOMAIN}`, skal bruge `${SQUIDEX_DOMAIN}`: `URLS__BASEURL` i platform, edge-aliaserne, bootstrap-scriptets cert og hosts-linje og edge-skabelonen. Det er en god test af, om "én kilde til domæner" faktisk holder: `grep -rn 'squidex\.\${ADMIN_DOMAIN}\|squidex.\$ADMIN_DOMAIN' .` må ikke finde noget bagefter.

### 4.3 Server-blokke i edge

Edge's skabeloner (`nginx/edge/conf.d/`) skal ikke længere servere filer eller kende `/cms/`. Det hører til web nu. Hvert kundedomæne bliver til:

```nginx
server {
    listen 443 ssl;
    http2 on;
    server_name ${ADMIN_DOMAIN} www.${ADMIN_DOMAIN};
    # ... bad_guys, tarpit, ssl_certificate, ssl-params som i dag ...

    set $site_upstream "http://${STACK_NAME}-web:80";

    location / {
        proxy_pass $site_upstream;
        proxy_http_version 1.1;
        include /etc/nginx/includes/proxy-params.conf;
    }
}
```

HTTP-blokken (redirect til HTTPS og ACME-challenge) er uændret. `50-squidex.conf.template` bruger `server_name ${SQUIDEX_DOMAIN};` og `http://platform-squidex:5000`.

Lav også en skabelon til marketing (`20-marketing.conf.template`). Den findes ikke i dag, så marketing har aldrig været routet. Det er rettet, når den er der.

### 4.4 Den skjulte fælde: envsubst-whitelisten

[env-substitution.sh](../../lib-bash/env-substitution.sh) kalder `envsubst` med en **fast liste** af variabler:

```bash
envsubst '${ADMIN_DOMAIN} ${MARKETING_DOMAIN} ${DOMAIN} ${LIMIT_RATE} ${ASSET_EXPIRES}' < ...
```

Listen er nødvendig. Uden den ville `envsubst` også erstatte nginx' egne variabler (`$host`, `$request_uri`) med tomme strenge. Men den betyder også, at `${STACK_NAME}` og `${SQUIDEX_DOMAIN}` bliver stående urørt i den genererede fil. Så fejler nginx på `server_name ${SQUIDEX_DOMAIN}`, eller den prøver at slå `${STACK_NAME}-web` op.

To muligheder:

- **Hurtig:** tilføj variablerne til listen. Det skal du gøre igen for hver ny variabel.
- **Holdbar:** udled listen fra selve skabelonen, og begræns den til variabler med store bogstaver i formen `${...}` (nginx' egne variabler er skrevet med små bogstaver og uden krøllede parenteser):

  ```bash
  local vars
  vars=$(grep -o '\${[A-Z_][A-Z0-9_]*}' "$template" | sort -u | tr '\n' ' ')
  envsubst "$vars" < "$template" > "$output"
  ```

Tjek bagefter med `grep -rn '\${' nginx/*/conf.d/*.conf`. Den må ikke give noget output.

Bootstrap-scriptet læser i dag kun `env/` (`process_templates "$PROJECT_ROOT/nginx" "$PROJECT_ROOT/env"`), men domænerne og `STACK_NAME` står i `.devcontainer/debian/.env`. Tjek, hvordan de i dag kommer ind i miljøet, før du antager, at `STACK_NAME` gør det samme.

### 4.5 `.gitignore`

De genererede `.conf`-filer er ignoreret med faste stier (`nginx/conf.d/10-admin.conf` osv.). Efter flytningen passer de ikke længere, og så kommer genererede filer med i dit næste commit. Ret reglerne, så de dækker `nginx/edge/conf.d/` og `nginx/web/conf.d/`. Tjek med `git status` efter bootstrap: der må ikke være nye `.conf`-filer.

### 4.6 Skift fra den gamle nginx til edge

```bash
docker rm -f polyhost-debian-nginx-1        # frigør port 80/443
docker compose -f stacks/edge/compose.yml --env-file .devcontainer/debian/.env up -d
docker compose -f stacks/edge/compose.yml --env-file .devcontainer/debian/.env exec nginx nginx -t
```

Fjern `nginx` fra `d-c.yml`.

**Verificér** (fra hosten eller fra devcontaineren via `edge-curl` med `-k https://...`):

```bash
curl -kI https://p-admin.local                 # som i fase 0
curl -kI https://p-marketing.local             # NYT: virkede ikke før
curl -kI https://squidex.p-admin.local         # som i fase 0
curl -k  https://p-admin.local/cms/healthz
docker compose -f stacks/edge/compose.yml --env-file .devcontainer/debian/.env exec nginx ls /usr/share/nginx/html/admin
# skal FEJLE: edge har ingen adgang til frontend/
```

**Øvelse:** Stop web (`docker stop demo-web-1` eller det navn, `docker ps` viser). Hvad svarer `curl -kI https://p-admin.local`? Og `https://squidex.p-admin.local`? Stop så platform i stedet. Hvad sker der med `/` og `/cms/`? (Forventet: kun det, der afhænger af den stoppede stack, giver 502. Edge kører videre. Det er den isolation, vi er ude efter.)

---

## Fase 5 — Saml det i dev med `include:`

**Mål:** VS Code starter stadig hele miljøet med ét klik, men de tre stacks er separate filer.

`d-c.yml` bliver til dev-delen plus includes:

```yaml
name: polyhost-debian

include:
  - path: ../../stacks/edge/compose.yml
    env_file: .env
  - path: ../../stacks/platform/compose.yml
    env_file: .env
  - path: ../../stacks/site/compose.yml
    env_file: .env

services:
  dev:
    # ... som før ...
    networks:
      - edge            # så du kan curle domæner og stacks inde fra devcontaineren

  playwright:
    # ... som før ...
    networks:
      - edge            # tests skal ramme https://<domæne> via edge-nginx' aliases

networks:
  edge:
    name: polyhost-edge
    external: true

volumes:
  # kun dev-volumes (claude, gh, zsh-history …)
```

Fjern det gamle `internal`-netværk, når intet bruger det længere.

**Forudsig først, test bagefter:**

1. Alle fire filer erklærer netværket `edge`. Accepterer `include` det, eller får du en fejl om en konflikt? Kør `config` og se. Hvis du får en konfliktfejl, er en mulig løsning at erklære `edge` kun i den fil, der bruger det, og lade dev-services bruge en anden nøgle med samme `name: polyhost-edge`.
2. `include:` folder alt ind i **samme** projekt (`polyhost-debian`). De `name:`-linjer, du satte øverst i `stacks/*/compose.yml`, bliver ignoreret, når de inkluderes. Tjek containernavnene med `docker ps` efter opstart. Hvad hedder de? Og hvad hedder web's alias stadig? (Aliaset kommer fra `STACK_NAME`, ikke fra projektnavnet, så det bør være uændret.)
3. Løses `env_file: .env` i forhold til `d-c.yml` eller den inkluderede fil? Tjek med `config | grep BASEURL`. Hvis domænet er tomt, så prøv med en sti, der er relativ til den anden fil.

Svarene på 1 og 3 kan variere mellem Compose-versioner (du kører v5.8.1). Derfor står de som øvelser og ikke som fakta. Skriv det, du finder ud af, ind i dette dokument.

**Verificér:** Stop de stacks, du startede for sig i fase 2–4 (`docker compose -f stacks/<x>/compose.yml down`), så du ikke har to af hver. Rebuild så devcontaineren fra VS Code, og gentag alle `curl`-kald fra fase 0. Diff gerne `config` med `development/snapshots/before.yml`.

**Advarsel:** Start ikke en stack alene (`-f stacks/platform/compose.yml up`), mens dev-projektet kører. Så får du to Mongo-containere på samme volume og en konflikt på port 8376. I dev er reglen: ét projekt.

---

## Fase 6 — Dit første nye subsite: `blog`

**Mål:** at gennemgå hele opskriften for et nyt subsite én gang. Bagefter er det bare at gentage den.

Læg mærke til, hvor lidt der rører edge. Det er pointen med opdelingen: næsten alt sker inde i kundens stack.

Trin 1–3 sker i kundens stack. Trin 4–8 sker i edge og platform, og i produktion er det ændringer i polyhost-server.

1. **Stack:** `BLOG_DOMAIN=p-blog.local` i [.env](../../.devcontainer/debian/.env)
2. **Stack:** `frontend/blog/index.html`
3. **Stack:** `nginx/web/conf.d/30-blog.conf.template`: kopi af admin-blokken med `server_name ${BLOG_DOMAIN} www.${BLOG_DOMAIN};` og `root /usr/share/nginx/html/blog;`
4. **Edge:** `nginx/edge/conf.d/30-blog.conf.template`: HTTP- og HTTPS-blok som admin, med cert-stien `/etc/letsencrypt/live/${BLOG_DOMAIN}/…` og `set $site_upstream "http://${STACK_NAME}-web:80";`
5. **Edge:** `${BLOG_DOMAIN}` og `www.${BLOG_DOMAIN}` som aliases i `stacks/edge/compose.yml`
6. **Edge:** cert og hosts-linje i [bootstrap-development.sh](../../scripts/bootstrap-development.sh):

   ```bash
   : "${BLOG_DOMAIN:?BLOG_DOMAIN missing in .devcontainer/debian/.env}"
   create_dev_cert "$BLOG_DOMAIN" "www.$BLOG_DOMAIN"
   ```

7. **Edge:** hvis du ikke har gjort whitelisten i 4.4 holdbar, så tilføj `${BLOG_DOMAIN}`.
8. **Platform:** hvis bloggen henter fra Squidex i browseren, skal domænet med i `IDENTITY__ALLOWEDORIGINS`.

**Generér og genindlæs sikkert**, for begge nginx:

```bash
task startup:bootstrap                    # på hosten
dc="docker compose -f .devcontainer/debian/d-c.yml"
$dc exec web   nginx -t && $dc exec web   nginx -s reload
$dc exec nginx nginx -t && $dc exec nginx nginx -s reload
```

**Vigtigt:** Edge er fælles for *alle* kunder og systemer på hosten. En fejl i én kundes konfiguration, f.eks. et cert, der mangler, får `nginx -t` til at fejle, og genstarter edge med en fejl, er **alle** nede. Kør derfor altid `-t` før `reload`, og brug `reload` i stedet for `restart`. Ved `reload` beholder nginx den gamle konfiguration, hvis den nye er ugyldig.

**Verificér:**

```bash
curl -kI https://p-blog.local
```

Når opskriften virker, så kopiér trin 1–8 ind i README, under "Extending this template".

---

## Fase 7 — Byg image til kundens stack

**Mål:** polyhost-server kan køre kundens stack ud fra et image på Docker Hub, uden adgang til repoet. I dev retter du stadig live.

Indtil nu har `web` fået `frontend/` og `nginx/web/` via bind mounts. Det virker kun, hvor repoet ligger. Nu deles det i tre:

| Fil | Opgave | Kører hvor |
| --- | --- | --- |
| `build/compose.yml` | **bygger** image og lægger det på Docker Hub | på din maskine eller i CI |
| `stacks/site/compose.yml` | **kører** image, ingen `build:`, ingen bind mounts | polyhost-server og dev |
| `stacks/site/compose.dev.yml` | lægger bind mounts **ovenpå**, så du kan rette live | kun dev |

At bygge og at køre er to forskellige handlinger. Derfor har polyhost-server aldrig brug for en build-kontekst eller for repoet, kun for `stacks/site/compose.yml` og en env-fil.

### 7.1 Docker Hub: offentligt betyder offentligt

Du bruger den gratis udgave af Docker Hub, så alle images er **offentlige**. Alle kan hente dem og se hvert lag, også lag, du har overskrevet i et senere trin i Dockerfilen. Statiske frontends er offentlige alligevel, så det er fint, men:

- **Kopiér aldrig `env/`, `.env`, certifikater eller nøgler ind i et image.** Det gælder også midlertidigt i et build-stage.
- Lav en `.dockerignore` i roden, der som udgangspunkt udelukker alt og kun lukker det ind, som image skal bruge:

  ```text
  # .dockerignore: alt er udelukket, undtagen det, image skal bruge
  *
  !frontend/
  !nginx/web/
  ```

- Gratis brugere har en grænse for, hvor mange gange de må hente images i timen. Log polyhost-server ind på Docker Hub (`docker login`), så grænsen er højere end for anonyme kald.

### 7.2 Dockerfile

`build/web.Dockerfile`:

```dockerfile
# Ét build-stage per subsite. I dag er der kun index.html, så de kopierer bare.
FROM node:22-alpine AS admin
WORKDIR /src
COPY frontend/admin/ .
# RUN npm ci && npm run build        ← når admin får build-værktøjer (se frontend/NPM.Security.Readme.md)

FROM node:22-alpine AS marketing
WORKDIR /src
COPY frontend/marketing/ .

FROM nginx:1.31.0-alpine-slim
COPY nginx/web/ /etc/nginx/
COPY --from=admin     /src/ /usr/share/nginx/html/admin/
COPY --from=marketing /src/ /usr/share/nginx/html/marketing/
```

Det giver **ét image for alle subsites**, og det passer med kontrakten i 1.2: én service per kunde. Når et subsite får build-værktøjer, kopierer det sidste trin `dist/` (eller hvad det nu hedder) i stedet for hele `/src/`, så `node_modules` ikke kommer med.

### 7.3 Skabelonerne genereres i containeren, ikke på hosten

Et image kan ikke vente på, at `task startup:bootstrap` kører på polyhost-server. Heldigvis gør nginx-image det selv: ved opstart kører den `envsubst` på alle `/etc/nginx/templates/*.template` og skriver resultatet til `/etc/nginx/conf.d/`. Det gælder også `-alpine-slim` (tjekket: `/docker-entrypoint.d/20-envsubst-on-templates.sh` findes, og det samme gør `envsubst`).

Flyt derfor web's skabeloner:

```bash
git mv nginx/web/conf.d/*.template nginx/web/templates/
```

Og giv `web` domænerne som miljøvariabler i `stacks/site/compose.yml`:

```yaml
    environment:
      ADMIN_DOMAIN: ${ADMIN_DOMAIN:?}
      MARKETING_DOMAIN: ${MARKETING_DOMAIN:?}
```

Scriptet erstatter kun variabler, der faktisk er sat i containerens miljø. `$host` og `$request_uri` bliver derfor stående. Whitelist-fælden fra 4.4 forsvinder altså for web, men den gælder stadig for edge, som du fortsat genererer på hosten.

**Forudsig først, test bagefter:** Bootstrap-scriptet finder alle `*.template` under `nginx/` rekursivt. Hvad sker der med `nginx/web/templates/` næste gang, du kører `task startup:bootstrap`? Er det et problem? (Hint: hvor ender filerne, og hvem læser dem?)

### 7.4 Build-compose

`build/compose.yml`:

```yaml
# Bygger kundens web-image. Kør:  docker compose -f build/compose.yml --env-file .devcontainer/debian/.env build
name: ${STACK_NAME:?}-build

services:
  web:
    image: ${DOCKERHUB_USER:?}/${STACK_NAME:?}-web:${TAG:?}
    build:
      context: ..                  # repo-roden, så .dockerignore i roden gælder
      dockerfile: build/web.Dockerfile
```

Tilføj `DOCKERHUB_USER` i `.env`. `TAG` skal være **uforanderlig**: brug git-commit (`TAG=$(git rev-parse --short HEAD)`), ikke `latest`. Med `latest` kan du ikke se, hvilken version polyhost-server kører, og du kan ikke rulle tilbage til den forrige.

Læg det i [Taskfile.yml](../../Taskfile.yml), så `TAG` altid bliver sat ens:

```yaml
  build:web:
    vars:
      TAG: { sh: git rev-parse --short HEAD }
    cmds:
      - TAG={{.TAG}} docker compose -f build/compose.yml --env-file .devcontainer/debian/.env build
      - TAG={{.TAG}} docker compose -f build/compose.yml --env-file .devcontainer/debian/.env push
```

**Læg mærke til:** `context: ..` er relativ til `build/`, altså repo-roden. `dockerfile:` er relativ til konteksten, ikke til compose-filen. Det er de to stier, der oftest bliver forkerte. Tjek med `config`.

### 7.5 Kør image, og læg dev ovenpå

`stacks/site/compose.yml` skifter bind mounts ud med image:

```yaml
services:
  web:
    image: ${DOCKERHUB_USER:?}/${STACK_NAME:?}-web:${TAG:?}
    environment:
      ADMIN_DOMAIN: ${ADMIN_DOMAIN:?}
      MARKETING_DOMAIN: ${MARKETING_DOMAIN:?}
    networks:
      edge:
        aliases:
          - ${STACK_NAME:?}-web
    restart: unless-stopped
```

`stacks/site/compose.dev.yml` lægger bind mounts ovenpå, så du ikke skal bygge for hver ændring:

```yaml
services:
  web:
    volumes:
      - ../../frontend/:/usr/share/nginx/html:ro
      - ../../nginx/web/templates/:/etc/nginx/templates:ro
```

Og `include:` i `d-c.yml` fletter de to filer. `path` må gerne være en liste:

```yaml
include:
  - path:
      - ../../stacks/site/compose.yml
      - ../../stacks/site/compose.dev.yml
    env_file: .env
```

I dev sætter du `TAG=dev` i `.env` og bygger én gang lokalt (`docker compose -f build/compose.yml ... build` uden `push`). Det image bliver kun brugt som fundament. Indholdet kommer fra dine bind mounts.

**Forudsig først, test bagefter:**

1. Hvorfor mounter `compose.dev.yml` kun `templates/` og ikke hele `nginx/web/` på `/etc/nginx`, som i fase 3? (Hint: hvor skriver scriptet fra 7.3 sine genererede filer, og hvad betyder `:ro`?)
2. Bliver bind mounts fra `compose.dev.yml` faktisk flettet ind via `include:`? Kør `config`, og se på `volumes:` under `web`.
3. Du retter `nginx/web/includes/proxy-params.conf`. Kommer ændringen med i dev uden at bygge? Og i produktion?

**Verificér:**

```bash
task build:web
docker run --rm --entrypoint ls "$DOCKERHUB_USER/demo-web:$TAG" /usr/share/nginx/html     # admin marketing
docker run --rm --entrypoint sh "$DOCKERHUB_USER/demo-web:$TAG" -c 'ls -a / /etc/nginx'  # ingen env/ eller .env
curl -kI https://p-admin.local                                                          # som i fase 0
```

Og på Docker Hub: åbn image's side, og se lagene. Står der noget, du ikke ville vise en fremmed?

---

## Fase 8 — Fejlfinding (tag den med i baghovedet)

| Symptom | Mest sandsynlige årsag | Sådan tjekker du |
| --- | --- | --- |
| 502 Bad Gateway | upstream er nede, forkert alias eller ikke på edge | `edge-curl http://demo-web/`, `nslookup demo-web` på edge (2.7) |
| Svarer *nogle gange* forkert | to services med samme navn eller alias på edge, f.eks. to kopier af skabelonen med samme `STACK_NAME` | `docker network inspect polyhost-edge` → se containerlisten |
| Forkert subsite vises | `Host` kom ikke igennem, eller intet `server_name` matcher i web | `edge-curl -H 'Host: …' http://demo-web/` |
| Squidex laver `http://`-links | web sender `$scheme` videre i stedet for edge's `X-Forwarded-Proto` (3.3) | `cat nginx/web/includes/proxy-params.conf` |
| nginx vil ikke starte | ugyldig konfiguration, manglende cert eller urørt `${VAR}` | `nginx -t`, `grep -rn '\${' nginx/*/conf.d/*.conf` |
| `${X}` tom i containeren | `.env` blev ikke læst for den fil | `docker compose ... config` |
| nginx har tom `/etc/nginx` | kildestien findes ikke på hosten, f.eks. forkert `WORKSPACE_DIR`, en absolut sti fra `.env` (2.5) eller en sti, der ikke blev rettet efter flytningen til `nginx/edge/` | `docker compose ... config`, og tjek `source:` på hosten |
| Ændring i frontend vises ikke i dev | `compose.dev.yml` blev ikke flettet ind, så web kører image's egne filer | `docker compose ... config`, se `volumes:` under `web` |
| Hemmelighed i offentligt image | `.dockerignore` lukker for meget ind | `docker run --rm --entrypoint sh <image> -c 'ls -a /'`, og se lagene på Docker Hub |
| Mongo er "tom" | volume er omdøbt | `docker volume ls`, sammenlign med fase 0 |
| Squidex-login looper/fejler | `URLS__BASEURL` kan ikke nås fra squidex-containeren | `docker compose exec squidex getent hosts squidex.p-admin.local` → skal give edge-nginx' IP |

---

## Fase 9 — Senere: produktion i polyhost-server

Behandl dette som pejlemærker, ikke som en opskrift. Det er et separat forløb i polyhost-server.

- **Kun `stacks/site/` flytter med.** `stacks/edge/` og `stacks/platform/` er lokale kopier. I produktion er det polyhost-server's egne, og de skal holdes i takt med dem, der findes her. Ændrer du noget i kopierne, så spørg: "Ville det også virke i polyhost-server?"
- **Hver kunde er sit eget projekt:**

  ```bash
  docker compose -f stacks/site/compose.yml --env-file /etc/polyhost/kunde-a.env up -d
  ```

  Her gælder `name: ${STACK_NAME}`, så hver kunde kan opdateres for sig. polyhost-server har kun brug for `stacks/site/compose.yml` og en env-fil. Alt andet ligger i image på Docker Hub (fase 7).
- **Udrulning:** byg og læg image på Docker Hub med `task build:web`, ret `TAG` i kundens env-fil på polyhost-server, og kør `up -d` igen. Rul tilbage ved at sætte den forrige `TAG`. Det er derfor, `TAG` skal være git-commit og ikke `latest`.
- **Ny kunde i polyhost-server:** et unikt `STACK_NAME`, en app i den fælles Squidex, domæner i edge (server-blokke, certifikater) og domænerne i Squidex' `IDENTITY__ALLOWEDORIGINS`.
- **Rigtige certifikater:** en `certbot`-container i polyhost-server's edge, der bruger HTTP-01 via den challenge-location, du allerede har, og kører `nginx -s reload` efter fornyelse. Det erstatter det ødelagte [scripts/certs/](../../scripts/certs/) (se README's Known gaps).
- **Ingen porte uden for edge.** I dag udgiver squidex `8376` og mailpit `8125`. Det er fint i dev, men i produktion har kun edge `ports:`.
- **Mail:** mailpit findes kun i dev. I produktion sender stacks via polyhost-server's mail.
- **Hemmeligheder:** `env/*.env` er placeholders til dev. Produktions-env-filer hører hjemme uden for repoet.
- **Adgang til Squidex fra sites:** [PLAN.AddYarp.md](PLAN.AddYarp.md) anbefaler anonym adgang med en læserolle (mulighed A), så `/cms/` bare sender videre til `platform-squidex`. Med én app per kunde er det rollen *i kundens app*, der giver læseadgang, så kunder ikke kan læse hinandens indhold.

---

## Valgfrit sidespor: `.localhost` i stedet for `.local`

`.local` er reserveret til mDNS. På Arch med GNOME kører avahi/nss-mdns typisk, og det kan give langsomme eller mærkelige navneopslag. `*.localhost` (f.eks. `admin.polyhost.localhost`) peger altid på 127.0.0.1 i Chrome og Firefox og i systemd-resolved, så du slipper for at redigere hosts-filen på hosten. Inde i Docker skal du stadig have aliases på edge-nginx. Ændringen er kun ét sted (`.env`) plus en ny kørsel af bootstrap, og det er en god lille øvelse i, om "én kilde til domæner" faktisk holder.

---

## Hvornår du er færdig

- [ ] `polyhost-edge` oprettes automatisk via `initializeCommand`
- [ ] mongo kan **ikke** nås fra edge (`nslookup mongo` på `polyhost-edge` fejler)
- [ ] kundens stack har præcis én service på edge, `${STACK_NAME}-web`, og ingen `ports:`
- [ ] edge har ingen adgang til `frontend/`
- [ ] edge starter, selvom både platform og site er stoppet
- [ ] `https://p-marketing.local` virker (det gjorde det ikke før)
- [ ] `blog`-subsitet svarer på `https://p-blog.local`, og opskriften står i README
- [ ] `task build:web` bygger `${STACK_NAME}-web:<git-commit>` og lægger det på Docker Hub, og image indeholder ingen hemmeligheder
- [ ] `stacks/site/compose.yml` har ingen `build:` og ingen bind mounts; dev får dem fra `compose.dev.yml`
- [ ] [CLAUDE.md](../../CLAUDE.md)s afsnit "Architecture" og README beskriver `stacks/` og `nginx/edge` + `nginx/web` i stedet for ét compose-projekt og én `nginx/`
- [ ] Dine svar på øvelserne i fase 3, 5 og 7 står i dette dokument
