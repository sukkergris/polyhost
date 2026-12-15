# PLAN: Opdel compose i edge, platform og sites

Status: udkast, implementeres i hånden som læringsforløb
Dato: 2026-12-09

Dette dokument er både en plan og en guide. Hver fase har et **mål**, **hvad du gør**, **hvordan du verificerer det** og **hvad du skal lægge mærke til**. Lav én fase ad gangen, og commit mellem hver fase. Så kan du altid gå et skridt tilbage.

---

## 1. Hvorfor overhovedet dele op?

I dag ligger alt i ét compose-projekt (`polyhost-debian` i [d-c.yml](../../.devcontainer/debian/d-c.yml)): dev-miljø, nginx, mongo, squidex, mailpit og playwright på ét netværk, `internal`. Det fungerer fint til ét site. Når der kommer flere sites og flere domæner, giver det tre problemer:

1. **Alt starter og stopper samlet.** Hvis du genstarter et site, rammer du også nginx og CMS for alle de andre.
2. **Alt kan se alt.** Ethvert site på `internal` kan tale direkte med Mongo. Det er unødvendig tillid.
3. **Produktion ligner ikke dev.** I produktion vil du deploye et site uden at røre resten.

Målet er tre slags stacks med hver sit ansvar:

```text
                         internet / browser
                                 │ 80/443
                    ┌────────────▼────────────┐
                    │  edge                   │  ejer porte, TLS, routing,
                    │  nginx (+ certbot)      │  sikkerhed (geo, tarpit, rate limit)
                    └────────────┬────────────┘
            netværk: polyhost-edge (external, fælles)
        ┌────────────────────────┼─────────────────────────┐
┌───────▼─────────┐     ┌────────▼────────┐       ┌────────▼────────┐
│ platform        │     │ sites/demo      │       │ sites/…         │
│ squidex  ───┐   │     │ web             │       │ web             │
│ mailpit     │   │     │ (db, kun lokalt)│       │                 │
│ mongo ◄─────┘   │     └─────────────────┘       └─────────────────┘
│ (kun platform-  │
│  netværk)       │
└─────────────────┘
```

**Kerneregel:** En service kommer kun på `polyhost-edge`, hvis nginx skal kunne nå den. Alt andet bliver på sin egen stacks private netværk.

---

## 2. Begreber du skal have styr på først

Læs dette afsnit grundigt. Alle fejl senere kan spores tilbage hertil.

### 2.1 Compose-projekt

Hver `docker compose`-kørsel hører til et **projekt** (topniveau `name:` eller `-p`). Projektnavnet bliver brugt som præfiks på containere, netværk og volumes, *medmindre* du selv sætter `name:` på dem. To kørsler med samme projektnavn ser hinandens containere og "rydder op" i dem (`--remove-orphans`, advarsler om orphan containers).

### 2.2 Netværk og Docker-DNS

Docker har en indbygget DNS-server på `127.0.0.11` (din nginx bruger den allerede, se [http-globals.conf:2](../../nginx/includes/http-globals.conf)). På hvert netværk, en container er tilmeldt, kan den slås op på:

- sit **service-navn** (`squidex`)
- sit **containernavn** (`polyhost-debian-squidex-1`)
- alle **aliases**, der er sat for *det* netværk

Aliases gælder kun for det netværk, de er defineret på. Det er pointen: du kan give en service et kort internt navn på stackens eget netværk og et unikt, "offentligt" navn på det fælles netværk.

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

Vi bruger `include:`, fordi `stacks/platform/compose.yml` skal kunne køre alene i produktion med sine egne relative stier og samtidig kunne trækkes ind i dev.

### 2.5 Docker-outside-of-docker: hvis stier

Din devcontainer bruger featuren `docker-outside-of-docker`. Det betyder, at `docker`-kommandoen i devcontaineren taler med **hostens** Docker-daemon. Bind mounts bliver derfor løst på **hosten**, ikke i devcontaineren.

Det er løst ved, at repoet er mountet på **samme absolutte sti** i devcontaineren som på hosten (`WORKSPACE_DIR` i [.env](../../.devcontainer/debian/.env)). Se [PLAN.SameHostPath.md](PLAN.SameHostPath.md) for baggrunden.

- `../../nginx` i en compose-fil giver `/home/theodor/Code/polyhost/polyhost/nginx`, uanset om compose kører på hosten eller i devcontaineren. Den sti findes på hosten. ✅
- Du kan derfor køre `docker compose -f stacks/edge/compose.yml up` direkte inde fra devcontaineren.

To ting skal du stadig passe på:

- **Absolutte stier i `.env` er altid hostens stier.** Brug relative stier i compose-filer, hvor du kan.
- **Kør ikke `up` på hele `d-c.yml` inde fra devcontaineren.** Den indeholder også `dev`, altså containeren du sidder i. Navngiv servicen (`up -d nginx`). Når stacks er delt op, forsvinder problemet, fordi `edge` og `platform` ikke indeholder `dev`.

### 2.6 Dit vigtigste værktøj: `docker compose config`

```bash
docker compose -f .devcontainer/debian/d-c.yml config
```

Den kommando udskriver den endelige, flettede model: alle variabler er indsat, alle stier er absolutte og alle includes er foldet ud. Kør den efter **hver** ændring, før du starter noget. Næsten alle fejl i denne guide kan ses her, før de bliver til en container, der ikke virker.

---

## 3. Mållayout i repoet

```text
stacks/
  edge/
    compose.yml          ← nginx (senere også certbot)
  platform/
    compose.yml          ← mongo, squidex, mailpit (senere yarp, se PLAN.AddYarp.md)
  sites/
    demo/
      compose.yml        ← første site, til at lære mønstret
nginx/                   ← bliver hvor den er (edge mounter den)
env/                     ← bliver hvor den er
frontend/                ← bliver hvor den er
.devcontainer/debian/
  d-c.yml                ← dev + playwright + include af stacks
  .env                   ← stadig eneste kilde til domæner
```

Vi lader `nginx/`, `env/` og `frontend/` blive i roden. Det giver færre ændringer på én gang, og [CLAUDE.md](../../CLAUDE.md) og README henviser allerede til de stier.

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

Efter hver fase skal de samme `curl`-kald give samme svar.

**Hvorfor ikke `/tmp`?** Inde i devcontaineren forsvinder `/tmp`, når du laver rebuild i fase 4, og det er netop dér, du skal diffe mod øjebliksbilledet. `development/snapshots/` ligger i repoet, som er mountet fra hosten, så filerne overlever. Mappen står i `.gitignore`.

**Læg mærke til:** Volumes som `polyhost-dev-mongo-data` har et eksplicit `name:` i [d-c.yml](../../.devcontainer/debian/d-c.yml). Det er derfor, dine data overlever, når services flytter til et andet projekt. **Behold de navne præcis som de er.** Hvis du omdøber dem, starter Mongo med en tom database (de gamle data findes stadig, men du ser dem ikke).

---

## Fase 1 — Opret det fælles netværk

**Mål:** `polyhost-edge` findes, før noget compose-projekt starter.

Netværket skal findes, *før* VS Code kører `docker compose up`. Det klarer `initializeCommand` i [devcontainer.json](../../.devcontainer/debian/devcontainer.json), som kører på hosten, før compose starter:

```jsonc
"initializeCommand": "docker network inspect polyhost-edge >/dev/null 2>&1 || docker network create polyhost-edge",
```

Tilføj gerne den samme kommando som en task i [Taskfile.yml](../../Taskfile.yml) (f.eks. `network:edge`), så du kan bruge den i produktion også.

**Verificér:**

```bash
docker network inspect polyhost-edge --format '{{.Name}} {{.Driver}}'
# polyhost-edge bridge
```

**Forudsig først, test bagefter:** Hvad sker der, hvis du sletter netværket og kører `docker compose up` på en stack, der har det som `external`? (Svar: Compose stopper med en fejl om, at netværket ikke findes. Det er en *god* fejl, fordi den er tydelig.)

---

## Fase 2 — Flyt mongo, squidex og mailpit til `platform`

**Mål:** CMS'et kører i sin egen stack, og Mongo kan kun nås fra platform.

Opret `stacks/platform/compose.yml`. Kopiér `mongo`, `squidex` og `mailpit` fra `d-c.yml`. Stierne er nu relative til `stacks/platform/` i stedet for `.devcontainer/debian/`. Begge mapper ligger to niveauer under roden, så `../../env/mongo.env` virker tilfældigvis uændret. Tjek det alligevel med `config`, for den held har du ikke, hvis du senere lægger en stack dybere (f.eks. `stacks/sites/demo/` er tre niveauer).

Skitse (kun de dele, der ændrer sig):

```yaml
name: polyhost-platform

services:
  mongo:
    # ... som før ...
    networks:
      - default            # KUN platformens eget netværk

  squidex:
    # ... som før ...
    environment:
      URLS__BASEURL: https://squidex.${ADMIN_DOMAIN}
      IDENTITY__ALLOWEDORIGINS: https://${ADMIN_DOMAIN};https://${MARKETING_DOMAIN}
    networks:
      default: {}          # så den kan nå mongo
      edge:
        aliases:
          - platform-squidex   # unikt navn på det fælles netværk

  mailpit:
    # ... som før ...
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

Fjern de tre services fra `d-c.yml` (endnu ikke `include` dem, det kommer i fase 4).

**Hvorfor aliaset `platform-squidex`?** Hvis et site senere også har en service, der hedder `squidex` (eller `api`, `web` …), registrerer begge navnet på `polyhost-edge`. Docker-DNS svarer så med *begge* IP-adresser, og nginx rammer en tilfældig af dem. Den fejl er svær at finde, fordi den kun sker af og til. Konvention: **alias på edge = `<stack>-<service>`**.

**Hvorfor skal squidex på edge?** Fordi nginx proxier til den. Squidex kalder desuden sin egen `URLS__BASEURL` (`https://squidex.p-admin.local`) fra sin egen container under login. For at det virker, skal navnet slås op til nginx, og det sker via nginx' aliases på edge (fase 3).

**Verificér:**

```bash
docker compose -f stacks/platform/compose.yml config | grep -A3 BASEURL
# domænet skal være indsat, ikke tomt
```

**Læg mærke til:** Bliver `${ADMIN_DOMAIN}` tomt i `config`? Det sker, fordi Compose kun læser `.env` fra projektets egen mappe (`stacks/platform/`), ikke fra `.devcontainer/debian/.env`. Løsningen kommer i fase 4 (`env_file` på `include`). Når du kører stacken alene, bruger du `--env-file .devcontainer/debian/.env` (dev) eller en rigtig produktions-env-fil.

---

## Fase 3 — Flyt nginx til `edge`

**Mål:** nginx er den eneste med porte mod omverdenen, og den finder alt via `polyhost-edge`.

Opret `stacks/edge/compose.yml`:

```yaml
name: polyhost-edge

services:
  nginx:
    image: nginx:1.31.0-alpine-slim
    pull_policy: missing
    volumes:
      - ../../nginx/:/etc/nginx:ro
      - ../../frontend/admin/:/usr/share/nginx/html/admin
      - ../../frontend/marketing/:/usr/share/nginx/html/marketing
      - ../../development/letsencrypt_challenges/:/var/www/letsencrypt_challenges
      - ../../development/letsencrypt/:/etc/letsencrypt:ro
    networks:
      edge:
        aliases:
          - ${ADMIN_DOMAIN}
          - www.${ADMIN_DOMAIN}
          - squidex.${ADMIN_DOMAIN}
          - www.squidex.${ADMIN_DOMAIN}
          - ${MARKETING_DOMAIN}
          - www.${MARKETING_DOMAIN}
    ports:
      - "80:80"
      - "443:443"
    restart: unless-stopped

networks:
  edge:
    name: polyhost-edge
    external: true
```

Ret upstream i [10-admin.conf.template](../../nginx/conf.d/10-admin.conf.template) og [50-squidex.conf.template](../../nginx/conf.d/50-squidex.conf.template):

```diff
-    set $squidex_upstream "http://squidex:5000";
+    set $squidex_upstream "http://platform-squidex:5000";
```

Kør derefter `task startup:bootstrap` på hosten, så `.conf`-filerne bliver genereret igen.

**Hvorfor virker det, selvom platform er nede?** Fordi upstream står i en *variabel*. Med `proxy_pass http://squidex:5000;` slår nginx navnet op ved opstart og nægter at starte, hvis det ikke findes. Med `set $x ...; proxy_pass $x;` sker opslaget ved hvert request via `resolver`. Det mønster har du allerede, og det er det, der gør uafhængige stacks mulige. **Brug det til alle upstreams fremover.**

En bivirkning af variabel-mønstret: `proxy_pass $var` med en URI-del opfører sig anderledes end en fast `proxy_pass`. Derfor bruger din `/cms/`-location `rewrite ... break` i stedet for en afsluttende `/`. Bevar det mønster, når du laver nye locations.

**Verificér:**

```bash
docker compose -f .devcontainer/debian/d-c.yml exec nginx nginx -t
curl -kI https://squidex.p-admin.local        # 200/302 som i fase 0
```

**Øvelse:** Stop squidex (`docker stop <container>`). Hvad svarer `curl -kI https://p-admin.local/cms/`? Og genstarter nginx stadig? (Forventet: 502 på `/cms/`, men nginx kører videre, og `/` virker. Det er den isolation, vi er ude efter.)

---

## Fase 4 — Saml det i dev med `include:`

**Mål:** VS Code starter stadig hele miljøet med ét klik, men stacks er nu separate filer.

`d-c.yml` bliver til dev-delen plus includes:

```yaml
name: polyhost-debian

include:
  - path: ../../stacks/edge/compose.yml
    env_file: .env
  - path: ../../stacks/platform/compose.yml
    env_file: .env

services:
  dev:
    # ... som før ...
    networks:
      - edge            # så du kan curle sites og services inde fra devcontaineren

  playwright:
    # ... som før ...
    networks:
      - edge            # tests skal ramme https://<domæne> via nginx' aliases

networks:
  edge:
    name: polyhost-edge
    external: true

volumes:
  # kun dev-volumes (claude, gh, zsh-history …)
```

Fjern det gamle `internal`-netværk, når intet bruger det længere.

**Forudsig først, test bagefter:**

1. Alle tre filer erklærer netværket `edge`. Accepterer `include` det, eller får du en fejl om en konflikt? Kør `config` og se. Hvis du får en konfliktfejl, er en mulig løsning at erklære `edge` kun i den fil, der bruger det, og lade dev-services bruge en anden nøgle med samme `name: polyhost-edge`.
2. `include:` folder alt ind i **samme** projekt (`polyhost-debian`). De `name:`-linjer, du satte øverst i `stacks/*/compose.yml`, bliver ignoreret, når de inkluderes. Tjek containernavnene med `docker ps` efter opstart. Hvad hedder de?
3. Løses `env_file: .env` i forhold til `d-c.yml` eller den inkluderede fil? Tjek med `config | grep BASEURL`. Hvis domænet er tomt, så prøv med en sti, der er relativ til den anden fil.

Svarene på 1 og 3 kan variere mellem Compose-versioner. Derfor står de som øvelser og ikke som fakta. Skriv det, du finder ud af, ind i dette dokument.

**Verificér:** Rebuild devcontaineren fra VS Code, og gentag alle `curl`-kald fra fase 0. Diff gerne `config` med `development/snapshots/before.yml`. De services, der er tilbage, skal se ens ud, bortset fra netværk og stier.

**Advarsel:** Start ikke en stack alene (`-f stacks/platform/compose.yml up`), mens dev-projektet kører. Så får du to Mongo-containere på samme volume og en konflikt på port 8376. I dev er reglen: ét projekt.

---

## Fase 5 — Dit første site: `demo`

**Mål:** at gennemgå hele opskriften for et nyt site én gang med en triviel container. Bagefter er det bare at gentage den.

Brug `traefik/whoami` som web-service. Det er en lille container, der svarer med de request-headers, den modtager, så du kan se præcis, hvad nginx sender videre (`Host`, `X-Forwarded-*`). (Det er kun et test-image. Det har intet at gøre med Traefik som proxy.)

### 5.1 Domæne

I [.devcontainer/debian/.env](../../.devcontainer/debian/.env):

```env
DEMO_DOMAIN=p-demo.local
```

### 5.2 Compose

`stacks/sites/demo/compose.yml`:

```yaml
name: polyhost-site-demo

services:
  web:
    image: traefik/whoami
    networks:
      edge:
        aliases:
          - demo-web
    restart: unless-stopped

networks:
  edge:
    name: polyhost-edge
    external: true
```

Tilføj den til `include:` i `d-c.yml`. Får sitet senere en database, kommer den kun på `default` (ligesom Mongo i platform).

### 5.3 nginx-skabelon

Opret `nginx/conf.d/20-demo.conf.template`. Kopiér HTTP→HTTPS-blokken og HTTPS-blokken fra `10-admin.conf.template`, sæt `server_name ${DEMO_DOMAIN} www.${DEMO_DOMAIN};`, cert-stien `/etc/letsencrypt/live/${DEMO_DOMAIN}/…`, og:

```nginx
    set $demo_upstream "http://demo-web:80";

    location / {
        proxy_pass $demo_upstream;
        proxy_http_version 1.1;
        include /etc/nginx/includes/proxy-params.conf;
    }
```

Tilføj også `${DEMO_DOMAIN}` og `www.${DEMO_DOMAIN}` til nginx' aliases i `stacks/edge/compose.yml`.

### 5.4 Den skjulte fælde: envsubst-whitelisten

[env-substitution.sh](../../lib-bash/env-substitution.sh) kalder `envsubst` med en **fast liste** af variabler:

```bash
envsubst '${ADMIN_DOMAIN} ${MARKETING_DOMAIN} ${DOMAIN} ${LIMIT_RATE} ${ASSET_EXPIRES}' < ...
```

Listen er nødvendig. Uden den ville `envsubst` også erstatte nginx' egne variabler (`$host`, `$request_uri`) med tomme strenge. Men det betyder også, at `${DEMO_DOMAIN}` bliver stående urørt i den genererede fil, og nginx fejler så på `server_name ${DEMO_DOMAIN}`.

To muligheder:

- **Hurtig:** tilføj `${DEMO_DOMAIN}` til listen. Det skal du gøre igen for hvert nyt site.
- **Holdbar:** udled listen fra selve skabelonen, og begræns den til variabler med store bogstaver i formen `${...}` (nginx' egne variabler er skrevet med små bogstaver og uden krøllede parenteser):

  ```bash
  local vars
  vars=$(grep -o '\${[A-Z_][A-Z0-9_]*}' "$template" | sort -u | tr '\n' ' ')
  envsubst "$vars" < "$template" > "$output"
  ```

  Tjek bagefter med `grep -n '\${' nginx/conf.d/*.conf`. Den må ikke give noget output.

### 5.5 Certifikat og hosts

I [bootstrap-development.sh](../../scripts/bootstrap-development.sh):

```bash
: "${DEMO_DOMAIN:?DEMO_DOMAIN missing in .devcontainer/debian/.env}"
create_dev_cert "$DEMO_DOMAIN" "www.$DEMO_DOMAIN"
```

Kør `task startup:bootstrap` på hosten.

### 5.6 Genindlæs nginx sikkert

```bash
docker compose -f .devcontainer/debian/d-c.yml exec nginx nginx -t \
  && docker compose -f .devcontainer/debian/d-c.yml exec nginx nginx -s reload
```

**Vigtigt:** nginx er nu fælles for *alle* sites. En fejl i ét sites konfiguration (f.eks. et cert, der mangler) får `nginx -t` til at fejle. Og genstarter nginx med en fejl, er **alle** sites nede. Kør derfor altid `-t` før `reload`, og brug `reload` i stedet for `restart`. Ved `reload` beholder nginx den gamle konfiguration, hvis den nye er ugyldig.

**Verificér:**

```bash
curl -k https://p-demo.local
# whoami-svar med Host: p-demo.local og X-Forwarded-Proto: https
```

### 5.7 Opskrift-tjekliste for næste site

Når demo virker, er det her hele opskriften. Kopiér den ind i README, når du har brugt den to gange:

1. `XXX_DOMAIN` i `.devcontainer/debian/.env`
2. `stacks/sites/xxx/compose.yml` med alias `xxx-<service>` på edge
3. `include:` i `d-c.yml`
4. `nginx/conf.d/2N-xxx.conf.template` med `set $upstream` + `proxy_pass $upstream`
5. nginx-aliases i `stacks/edge/compose.yml`
6. `create_dev_cert` + guard i `bootstrap-development.sh` (+ whitelist, hvis du ikke har gjort den holdbar)
7. `task startup:bootstrap` → `nginx -t` → `nginx -s reload`
8. Hvis sitet bruger Squidex fra browseren: tilføj domænet til `IDENTITY__ALLOWEDORIGINS` i platform

---

## Fase 6 — Fejlfinding (tag den med i baghovedet)

| Symptom | Mest sandsynlige årsag | Sådan tjekker du |
| --- | --- | --- |
| 502 Bad Gateway | upstream er nede, forkert alias eller ikke på edge | `docker compose exec nginx getent hosts demo-web` |
| Svarer *nogle gange* forkert | to services med samme navn/alias på edge | `docker network inspect polyhost-edge` → se containerlisten |
| nginx vil ikke starte | ugyldig konfiguration, manglende cert eller urørt `${VAR}` | `nginx -t`, `grep '\${' nginx/conf.d/*.conf` |
| `${X}` tom i containeren | `.env` blev ikke læst for den fil | `docker compose ... config` |
| nginx har tom `/etc/nginx` | kildestien findes ikke på hosten, f.eks. forkert `WORKSPACE_DIR` eller en absolut sti fra `.env` (2.5) | `docker compose ... config`, og tjek `source:` på hosten |
| Mongo er "tom" | volume er omdøbt | `docker volume ls`, sammenlign med fase 0 |
| Squidex-login looper/fejler | `URLS__BASEURL` kan ikke nås fra squidex-containeren | `docker compose exec squidex getent hosts squidex.p-admin.local` → skal give nginx' IP |

`getent hosts <navn>` inde i en container er dit stetoskop til Docker-DNS. Brug det, før du begynder at gætte.

---

## Fase 7 — Senere: produktion

Behandl dette som pejlemærker, ikke som en opskrift. Det er et separat forløb.

- **Start stacks hver for sig** på serveren, i rækkefølgen netværk → platform → sites → edge (edge kan faktisk starte når som helst takket være variabel-upstreams):

  ```bash
  docker network create polyhost-edge
  docker compose -f stacks/platform/compose.yml --env-file /etc/polyhost/prod.env up -d
  docker compose -f stacks/edge/compose.yml     --env-file /etc/polyhost/prod.env up -d
  ```

  Her gælder deres egne `name:`-linjer, så hver stack er sit eget projekt og kan opdateres for sig.
- **Rigtige certifikater:** læg en `certbot`-container i `stacks/edge/`, der deler `development/letsencrypt*`-mapperne (i produktion: rigtige stier) med nginx, bruger HTTP-01 via den challenge-location, du allerede har, og kører `nginx -s reload` efter fornyelse. Det erstatter det ødelagte [scripts/certs/](../../scripts/certs/) (se README's Known gaps).
- **Ingen porte uden for edge.** I dag udgiver squidex `8376` og mailpit `8125`. Det er fint i dev, men i produktion bør kun nginx have `ports:`.
- **Hemmeligheder:** `env/*.env` er placeholders til dev. Produktions-env-filer hører hjemme uden for repoet.
- **Adgang til Squidex fra sites:** [PLAN.AddYarp.md](PLAN.AddYarp.md) anbefaler nu anonym adgang med en læserolle (mulighed A), så `/cms/` bare proxier direkte til `platform-squidex`. Kun hvis der bliver behov for mere, kommer njs i edge (B) eller Yarp i `stacks/platform/` med aliaset `platform-yarp` (C).

---

## Valgfrit sidespor: `.localhost` i stedet for `.local`

`.local` er reserveret til mDNS. På Arch med GNOME kører avahi/nss-mdns typisk, og det kan give langsomme eller mærkelige navneopslag. `*.localhost` (f.eks. `admin.polyhost.localhost`) peger altid på 127.0.0.1 i Chrome og Firefox og i systemd-resolved, så du slipper for at redigere hosts-filen på hosten. Inde i Docker skal du stadig have aliases på nginx. Ændringen er kun ét sted (`.env`) plus en ny kørsel af bootstrap, og det er en god lille øvelse i, om "én kilde til domæner" faktisk holder.

---

## Hvornår du er færdig

- [ ] `polyhost-edge` oprettes automatisk via `initializeCommand`
- [ ] mongo kan **ikke** nås fra nginx (`docker compose exec nginx getent hosts mongo` giver intet)
- [ ] nginx starter, selvom platform er stoppet
- [ ] demo-sitet svarer på `https://p-demo.local`
- [ ] Opskriften i 5.7 er afprøvet og flyttet til README
- [ ] [CLAUDE.md](../../CLAUDE.md)s afsnit "Architecture" er opdateret, så det beskriver `stacks/` i stedet for ét compose-projekt
- [ ] Dine svar på øvelserne i fase 4 står i dette dokument
