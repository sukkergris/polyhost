<!-- markdownlint-disable MD033 -- <details>-blokke skjuler svarene, så du forudsiger før du tester -->

# PLAN: Lær nginx og envsubst, trin for trin

Status: klar til brug
Dato: 2026-12-15

Dette er et læringsforløb, der forbereder dig til [PLAN.EdgeAndPlatform.md](PLAN.EdgeAndPlatform.md). Du arbejder i et lille, isoleret lab, så du kan ødelægge ting uden at røre dit rigtige miljø. Hvert trin bygger på det forrige og slutter med en kobling til noget, du allerede har i repoet.

Hvert trin følger samme mønster:

1. **Mål:** hvad du skal kunne bagefter
2. **Gør:** en lille konfiguration, du selv skriver
3. **Forudsig, test:** skriv dit gæt ned *før* du kører kommandoen. Svaret står foldet sammen under spørgsmålet. Fold det først ud, når du har testet.
4. **I repoet:** hvor du ser det samme i polyhost

Regn med 20–40 minutter per trin. Trin 1–9 er nginx, trin 10–13 er envsubst, og trin 14 samler det hele.

---

## Trin 0 — Byg dit lab

**Mål:** en nginx, du kan genindlæse på sekunder, og et værktøj til at sende requests til den.

Labbet ligger i repoet, fordi mappen skal findes på hosten (docker-outside-of-docker, se [PLAN.SameHostPath.md](PLAN.SameHostPath.md)). Tilføj `/development/nginx-lab/` til `.gitignore`, så det ikke kommer med i commits.

```bash
mkdir -p development/nginx-lab/conf.d
cd development/nginx-lab

docker network create nginx-lab

# Upstream til senere trin: svarer med de headers og den sti, den modtager
docker run -d --rm --name app --network nginx-lab traefik/whoami

# Selve labbet. Hele conf.d-mappen er mountet, ikke enkelte filer (se "Læg mærke til")
docker run -d --rm --name lab --network nginx-lab \
  -v "$PWD/conf.d:/etc/nginx/conf.d:ro" \
  nginx:1.31.0-alpine-slim
```

Sæt din devcontainer på lab-netværket, så du kan nå `lab` og `app` ved navn med din egen curl:

```bash
docker network connect nginx-lab polyhost-debian-dev-1
```

Læg disse hjælpere i din shell (eller i `~/.zshrc`):

```bash
lab-curl()   { curl -s "$@"; }
lab-reload() { docker exec lab nginx -t && docker exec lab nginx -s reload; }
lab-logs()   { docker logs --tail 20 lab; }
```

Du kan ikke bruge `curl localhost` fra din devcontainer. `localhost` er din devcontainer selv, ikke hosten og ikke `lab`. Navne som `lab` og `app` findes kun i Dockers DNS for containere på det samme netværk. Det er derfor, din devcontainer skal med på `nginx-lab`, præcis som den er med på `internal` i compose. Forbindelsen forsvinder ved en rebuild af din devcontainer. Så kører du bare `docker network connect` igen.

Alternativet er en engangscontainer pr. kald (`docker run --rm --network nginx-lab curlimages/curl ...`). Det virker, men hvert kald tager knap et sekund, og det ødelægger målingerne i trin 9.

**Læg mærke til:** Mount *mapper*, ikke enkelte filer. Mange editorer gemmer ved at skrive en ny fil og omdøbe den. En bind mount af en enkelt fil peger stadig på den gamle fil, så nginx ser aldrig din ændring. Det er en klassisk "men jeg HAR jo rettet den"-fejl.

---

## Trin 1 — Den mindste server, og dit vigtigste debug-trick

**Mål:** at kende kredsløbet *ret → `nginx -t` → reload → test* og at kunne få nginx til at fortælle, hvad den ser.

`conf.d/10-lab.conf`:

```nginx
server {
    listen 80;
    default_type text/plain;

    location / {
        return 200 "host=$host uri=$uri request_uri=$request_uri args=$args\n";
    }
}
```

```bash
lab-reload
lab-curl http://lab/
lab-curl 'http://lab/a/../b/%20c?x=1'
```

**Forudsig, test:** Hvad er forskellen på `$uri` og `$request_uri` i det andet kald?

<details><summary>Svar</summary>

`$request_uri` er præcis det, klienten sendte, inklusive query-string og uden normalisering (`/a/../b/%20c?x=1`). `$uri` er normaliseret og dekodet (`/b/ c`) og ændrer sig, hvis en `rewrite` eller `try_files` ændrer den. Når du proxier eller logger, betyder valget af variabel meget.

</details>

**Forudsig, test:** Lav en tastefejl (fjern et `;`), og kør `lab-reload`. Kører nginx stadig med den gamle konfiguration?

<details><summary>Svar</summary>

Ja. `nginx -t` fejler, så `&&` forhindrer reload. Og selv hvis du kører `nginx -s reload` direkte, beholder nginx den gamle konfiguration, når den nye er ugyldig. Fejlen står i `lab-logs`. En `restart` ville derimod lade nginx være død. Det er derfor, edge altid skal have `-t` før `reload`.

</details>

**I repoet:** `return 200 "...$variabel..."` er det hurtigste værktøj, du har, når en location ikke opfører sig som forventet. Sæt det midlertidigt ind i den location, du er i tvivl om.

---

## Trin 2 — Hvilken server svarer? `server_name` og `Host`

**Mål:** at forstå, hvordan nginx vælger server-blok, og hvad der sker, når intet matcher.

```nginx
server {
    listen 80;
    server_name admin.lab;
    default_type text/plain;
    return 200 "admin\n";
}

server {
    listen 80;
    server_name marketing.lab www.marketing.lab;
    default_type text/plain;
    return 200 "marketing\n";
}
```

```bash
lab-curl -H 'Host: admin.lab' http://lab/
lab-curl -H 'Host: www.marketing.lab' http://lab/
lab-curl -H 'Host: ukendt.lab' http://lab/
lab-curl http://lab/
```

**Forudsig, test:** Hvem svarer på `ukendt.lab` og på kaldet uden `-H`? Byt så rækkefølgen af de to blokke om. Ændrer svaret sig?

<details><summary>Svar</summary>

Matcher intet `server_name`, svarer *standardserveren* for den port. Uden `default_server` er det den første blok, nginx har læst, så rækkefølgen af filer og blokke afgør det. Det er skrøbeligt. Tilføj `listen 80 default_server;` på en tredje blok med `server_name _;` og `return 444;`, og prøv igen. `444` er nginx' særlige kode for "luk forbindelsen uden svar".

</details>

**I repoet:** [00-globals.conf](../../nginx/conf.d/00-globals.conf) er netop sådan en catch-all. Og web i EdgeAndPlatform fase 3 vælger subsite ud fra `Host` på denne måde.

---

## Trin 3 — Hvilken location vinder?

**Mål:** at kunne forudsige, hvilken `location` et request rammer.

Reglerne, i rækkefølge:

1. `location = /sti` (præcis match) vinder straks.
2. Ellers finder nginx det **længste** prefix-match og husker det.
3. Har det længste prefix `^~`, vinder det straks.
4. Ellers prøves regex-locations (`~` følsom for store/små bogstaver, `~*` ufølsom) **i den rækkefølge, de står i filen**. Det første match vinder.
5. Matcher ingen regex, vinder det prefix, nginx huskede i trin 2.

```nginx
server {
    listen 80;
    default_type text/plain;

    location = /img/logo.png { return 200 "A exact\n"; }
    location ^~ /img/         { return 200 "B ^~ prefix\n"; }
    location /img/big/        { return 200 "C longer prefix\n"; }
    location ~* \.png$        { return 200 "D regex png\n"; }
    location /                { return 200 "E fallback\n"; }
}
```

**Forudsig, test:** Skriv dit svar for hvert kald, før du kører dem:

```bash
for p in /img/logo.png /img/x.png /img/big/x.png /other/x.PNG /other/x.txt; do
  printf '%-16s ' "$p"; lab-curl "http://lab$p"
done
```

<details><summary>Svar</summary>

- `/img/logo.png` → A (præcis)
- `/img/x.png` → B (længste prefix er `/img/` med `^~`, så regex bliver aldrig prøvet)
- `/img/big/x.png` → D. Det længste prefix er `/img/big/` (C), og den har *ikke* `^~`, så regex bliver prøvet, og D matcher.
- `/other/x.PNG` → D (`~*` ignorerer store/små bogstaver)
- `/other/x.txt` → E

Det tredje kald overrasker de fleste. Et længere prefix slår ikke en regex, medmindre det har `^~`.

</details>

**I repoet:** [static-assets.conf](../../nginx/includes/static-assets.conf) bruger `^~/img/` netop for at forhindre, at regex-locations længere nede tager over.

---

## Trin 4 — Filer: `root`, `alias`, `try_files`

**Mål:** at servere statiske filer og forstå, hvordan nginx regner stien ud.

Læg et par filer i labbet, og mount dem:

```bash
mkdir -p html/admin/css && echo admin > html/admin/index.html && echo 'body{}' > html/admin/css/site.css
docker rm -f lab
docker run -d --rm --name lab --network nginx-lab \
  -v "$PWD/conf.d:/etc/nginx/conf.d:ro" -v "$PWD/html:/usr/share/nginx/html:ro" \
  nginx:1.31.0-alpine-slim
```

```nginx
server {
    listen 80;

    location /admin/ {
        root /usr/share/nginx/html;
        try_files $uri $uri/ /admin/index.html;
    }

    location /static/ {
        alias /usr/share/nginx/html/admin/css/;
    }
}
```

**Forudsig, test:** Hvilken fil på disken læser nginx for `/admin/css/site.css` og for `/static/site.css`? Og hvad svarer `/admin/findes/ikke`?

<details><summary>Svar</summary>

- `root` **tilføjer** hele URI'en: `/usr/share/nginx/html` + `/admin/css/site.css`.
- `alias` **erstatter** den del, location matchede: `/static/` bliver til `/usr/share/nginx/html/admin/css/`, så du får `.../css/site.css`.
- `/admin/findes/ikke` findes ikke som fil eller mappe, så `try_files` falder tilbage til `/admin/index.html`. Det er sådan, single-page apps får alle stier til at vise `index.html`.

</details>

**Forudsig, test:** Skift `location /static/` ud med `location /static` (uden afsluttende `/`). Hvad svarer `/static../admin/index.html`?

<details><summary>Svar</summary>

Med `alias` og en location uden `/` til sidst kan en angriber gå et niveau op ("off-by-slash"). Hold altid location og alias ens: begge med `/` til sidst eller begge uden. Brug `root`, når du kan.

</details>

**I repoet:** `location /` i [10-admin.conf.template](../../nginx/conf.d/10-admin.conf.template) bruger `root` + `try_files ... /index.html`.

---

## Trin 5 — `proxy_pass` og den afsluttende skråstreg

**Mål:** at vide præcis, hvilken sti upstream modtager.

```nginx
server {
    listen 80;

    location /a/ { proxy_pass http://app; }
    location /b/ { proxy_pass http://app/; }
    location /c/ { proxy_pass http://app/inner/; }
}
```

**Forudsig, test:** Hvilken sti ser `app` (`whoami` skriver den på første linje, `GET /...`) for hvert kald?

```bash
for p in /a/x /b/x /c/x; do lab-curl "http://lab$p" | head -1; done
```

<details><summary>Svar</summary>

- `/a/x` → `GET /a/x`. Uden URI-del i `proxy_pass` sendes den oprindelige URI uændret.
- `/b/x` → `GET /x`. Med en URI-del (her bare `/`) erstattes det, location matchede, med URI-delen.
- `/c/x` → `GET /inner/x`. Samme regel.

En enkelt `/` i `proxy_pass` ændrer altså, hvad upstream ser. I trin 7 ser du, at reglen ændrer sig igen, når der er en variabel med.

</details>

---

## Trin 6 — Headers gennem en proxy, og gennem to

**Mål:** at forstå, hvad upstream ved om den oprindelige klient, og hvorfor to proxy-lag ødelægger det.

```nginx
server {
    listen 80;
    location / {
        proxy_pass http://app;
        proxy_set_header Host              $host;
        proxy_set_header X-Forwarded-Proto $scheme;
        proxy_set_header X-Forwarded-For   $remote_addr;
    }
}
```

```bash
lab-curl -H 'Host: admin.lab' http://lab/
```

**Forudsig, test:** Fjern linjen med `Host`. Hvad ser `whoami` nu som `Host`?

<details><summary>Svar</summary>

`Host: app`. Uden `proxy_set_header Host` sender nginx navnet fra `proxy_pass`. Upstream kan så ikke se, hvilket domæne browseren bad om, og alle subsites ser ens ud for den.

</details>

**Byg to lag:** start en lab nummer to, `edge`, foran `lab`, der selv sender `X-Forwarded-Proto https` (som om den havde lavet TLS):

```bash
mkdir -p edge.d
cat > edge.d/edge.conf <<'EOF'
server {
    listen 80;
    location / {
        proxy_pass http://lab;
        proxy_set_header Host              $host;
        proxy_set_header X-Forwarded-Proto https;
        proxy_set_header X-Forwarded-For   $remote_addr;
    }
}
EOF
docker run -d --rm --name edge --network nginx-lab -v "$PWD/edge.d:/etc/nginx/conf.d:ro" nginx:1.31.0-alpine-slim
lab-curl -H 'Host: admin.lab' http://edge/
```

**Forudsig, test:** Hvad står der i `X-Forwarded-Proto` og `X-Forwarded-For`, når `whoami` modtager kaldet?

<details><summary>Svar</summary>

`X-Forwarded-Proto: http` og `X-Forwarded-For: <IP for edge>`. `lab` overskriver det, `edge` satte, med sine egne `$scheme` og `$remote_addr`. Ret `lab` til `$http_x_forwarded_proto` og `$proxy_add_x_forwarded_for`, og prøv igen. Nu ser du `https` og begge IP-adresser.

</details>

**I repoet:** Det er præcis fælden i EdgeAndPlatform fase 3.3. Sammenlign med [proxy-params.conf](../../nginx/includes/proxy-params.conf).

---

## Trin 7 — Variabler, `resolver` og nginx, der starter uden upstream

**Mål:** at forstå, hvorfor polyhost skriver `set $upstream ...; proxy_pass $upstream;`.

```nginx
server {
    listen 80;
    location / { proxy_pass http://findes-ikke:80; }
}
```

**Forudsig, test:** Hvad gør `lab-reload`?

<details><summary>Svar</summary>

`nginx -t` fejler med `host not found in upstream "findes-ikke"`. Med et fast navn slår nginx det op, mens konfigurationen indlæses. Er det væk, nægter nginx at starte, og ved reload afviser den den nye konfiguration.

</details>

Skift til en variabel:

```nginx
server {
    listen 80;
    set $up "http://findes-ikke:80";
    location / { proxy_pass $up; }
}
```

**Forudsig, test:** Går `lab-reload` igennem nu? Hvad svarer `lab-curl http://lab/`, og hvad står der i `lab-logs`?

<details><summary>Svar</summary>

Reload går igennem, men kaldet giver 502, og loggen siger `no resolver defined to resolve findes-ikke`. Med en variabel slår nginx navnet op ved hvert request, og det kræver direktivet `resolver`. Tilføj `resolver 127.0.0.11 valid=10s ipv6=off;` (Docker-DNS). Så giver kaldet 502 med `could not be resolved`, og når du sætter `$up` til `http://app:80`, virker det.

</details>

**Forudsig, test:** Skriv `set $up "http://app:80/";` (med `/` til sidst), og kald `/hvad/som/helst`. Hvilken sti ser `whoami`?

<details><summary>Svar</summary>

`GET /`, for *alle* stier. Når `proxy_pass` indeholder en variabel og en URI-del, sendes URI-delen præcis som den står og erstatter hele den oprindelige URI. Derfor bruger `/cms/` i polyhost `rewrite ^/cms/(.*)$ /$1 break;` og en `proxy_pass $squidex_upstream;` uden sti.

</details>

**I repoet:** [http-globals.conf:2](../../nginx/includes/http-globals.conf) og `/cms/`-blokken i [10-admin.conf.template](../../nginx/conf.d/10-admin.conf.template).

---

## Trin 8 — Kontekster og arv: fælden med `add_header`

**Mål:** at forstå, hvilke direktiver der arves fra `http` → `server` → `location`, og hvornår arven forsvinder.

```nginx
server {
    listen 80;
    default_type text/plain;
    add_header X-Frame-Options DENY;

    location /a/ { return 200 "a\n"; }
    location /b/ { add_header Cache-Control no-cache; return 200 "b\n"; }
}
```

**Forudsig, test:** Hvilke headers får `/a/` og `/b/`?

```bash
lab-curl -I http://lab/a/
lab-curl -I http://lab/b/
```

<details><summary>Svar</summary>

`/a/` får `X-Frame-Options`. `/b/` får **kun** `Cache-Control`. Reglen er: `add_header` arves kun fra niveauet over, hvis der *ingen* `add_header` står på det aktuelle niveau. Det samme gælder `proxy_set_header`. Derfor ligger sikkerheds-headers typisk i en include-fil, som du inkluderer i hver location, der selv sætter headers.

</details>

**I repoet:** [security-headers.conf](../../nginx/includes/security-headers.conf) og [static-assets.conf](../../nginx/includes/static-assets.conf). Tjek, om en location i static-assets sætter `add_header` og dermed mister sikkerheds-headers fra serverniveau.

---

## Trin 9 — `map`, `geo` og `limit_req`

**Mål:** at kunne læse polyhosts sikkerheds-includes.

```nginx
geo $is_trusted {
    default 0;
    172.16.0.0/12 1;     # Docker-netværk
}

map $http_user_agent $is_bot {
    default 0;
    ~*(curl|bot) 1;
}

limit_req_zone $binary_remote_addr zone=lab:1m rate=1r/s;

server {
    listen 80;
    default_type text/plain;
    location / {
        limit_req zone=lab burst=2 nodelay;
        return 200 "trusted=$is_trusted bot=$is_bot\n";
    }
}
```

`geo`, `map` og `limit_req_zone` hører til `http`-niveau. Filer i `conf.d/` bliver inkluderet *inde i* `http { }` i `nginx.conf`, så de virker her.

**Forudsig, test:** Hvad viser første kald? Og hvor mange af ti kald i træk får 200?

```bash
lab-curl http://lab/
for i in $(seq 10); do lab-curl -o /dev/null -w '%{http_code} ' http://lab/; done; echo
```

<details><summary>Svar</summary>

`trusted=1 bot=1`: kaldet kommer fra Docker-netværket, og user-agent er `curl/...`. Af de ti kald får cirka 3 svaret 200 (ét plus `burst=2`), resten 503. Sæt `limit_req_status 429;` for at få den mere korrekte statuskode.

Det forudsætter, at kaldene kommer hurtigt efter hinanden, som med din egen curl fra trin 0. Med `1r/s` får du et nyt "token" hvert sekund. Tager hvert kald næsten et sekund (fx en engangscontainer pr. kald), når nginx at fylde op mellem kaldene, og næsten alle får 200. Prøv selv: `for i in $(seq 10); do lab-curl -o /dev/null -w '%{http_code} ' http://lab/; sleep 1; done`.

`map` og `geo` bliver først regnet ud, når en variabel bliver brugt. De koster altså intet, hvis de ikke bliver brugt.

</details>

**I repoet:** [good-guys.conf](../../nginx/includes/good-guys.conf), [bad-guys.conf](../../nginx/includes/bad-guys.conf), [rate-limiting.conf](../../nginx/includes/rate-limiting.conf). Læs dem nu. Du burde kunne forklare hver linje. Og overvej: hvorfor giver de kun mening i edge og ikke i web bag edge? (Svaret er i trin 6.)

---

## Trin 10 — envsubst i shell

**Mål:** at forstå, hvad `envsubst` gør, og hvorfor den er farlig for nginx-filer.

```bash
export DOMAIN=admin.lab
echo 'server_name ${DOMAIN}; return 301 https://$host$request_uri;' | envsubst
```

**Forudsig, test:** Hvad bliver der af `$host` og `$request_uri`?

<details><summary>Svar</summary>

De bliver til tomme strenge: `return 301 https://;`. `envsubst` uden argument erstatter *alle* `$VAR` og `${VAR}`, og variabler, der ikke findes, bliver til ingenting. Der kommer ingen fejl. nginx-konfigurationen er bare stille og roligt ødelagt.

</details>

Med en whitelist:

```bash
echo 'server_name ${DOMAIN}; return 301 https://$host$request_uri;' | envsubst '${DOMAIN}'
```

Nu bliver kun `DOMAIN` erstattet. `$host` står urørt.

**Forudsig, test:** Kør dette i en ny shell:

```bash
STACK=demo
echo 'proxy_pass http://${STACK}-web;' | envsubst '${STACK}'
```

<details><summary>Svar</summary>

`proxy_pass http://-web;`. `STACK` er sat, men ikke **eksporteret**, så `envsubst`, der er et separat program, kan ikke se den. Brug `export STACK=demo`, eller `STACK=demo envsubst ...`.

</details>

---

## Trin 11 — Repoets egen renderer: `env-substitution.sh`

**Mål:** at forstå, hvad `task startup:bootstrap` gør med dine skabeloner, og at finde fælderne selv.

Læs [env-substitution.sh](../../lib-bash/env-substitution.sh) og `load_env_file` i [helpers.sh](../../lib-bash/helpers.sh). Svar på disse spørgsmål ud fra koden, *før* du tester:

1. Hvilke variabler bliver erstattet? Hvad sker der med `${STACK_NAME}` i en skabelon?
2. Eksporterer `load_env_file` variablerne, så `envsubst` kan se dem?
3. Hvor havner den genererede fil, og hvad hvis den allerede findes?
4. Hvad sker der, hvis en variabel på listen ikke er sat?

Test så dit svar på 1 i labbet:

```bash
mkdir -p tpl && echo 'server_name ${ADMIN_DOMAIN}; set $up "http://${STACK_NAME}-web";' > tpl/x.conf.template
(
  source lib-bash/header.sh   # kør fra repo-roden
  load_module env-substitution
  export ADMIN_DOMAIN=admin.lab STACK_NAME=demo
  process_template development/nginx-lab/tpl/x.conf.template
)
cat development/nginx-lab/tpl/x.conf
```

**Opgave:** Skriv den holdbare version fra EdgeAndPlatform 4.4, der udleder listen af variabler fra skabelonen selv. Test den på `x.conf.template`, og tjek med `grep -n '\${' tpl/x.conf`, at intet er tilbage. Så har du allerede løst en del af fase 4.

---

## Trin 12 — nginx-image's egen envsubst

**Mål:** at kende den anden måde at generere skabeloner på: inde i containeren ved opstart. Det er den, EdgeAndPlatform fase 7 bruger.

Læs scriptet:

```bash
docker run --rm --entrypoint cat nginx:1.31.0-alpine-slim /docker-entrypoint.d/20-envsubst-on-templates.sh
```

**Forudsig, test:** Find svarene i scriptet:

1. Hvilken mappe læser den skabeloner fra, og hvor skriver den resultatet?
2. Hvilke variabler bliver erstattet? Hvorfor bliver `$host` ikke ødelagt her, når den blev det i trin 10?

<details><summary>Svar</summary>

1. Fra `/etc/nginx/templates/*.template` til `/etc/nginx/conf.d/` (fjerner `.template`). Kan ændres med `NGINX_ENVSUBST_TEMPLATE_DIR`, `NGINX_ENVSUBST_OUTPUT_DIR` og `NGINX_ENVSUBST_TEMPLATE_SUFFIX`.
2. Scriptet bygger selv en whitelist af *alle variabler, der er sat i containerens miljø*. `host` er ikke en miljøvariabel, så `$host` bliver stående. Det er en automatisk version af whitelisten fra trin 10.

</details>

Prøv det:

```bash
mkdir -p templates
echo 'server { listen 80; server_name ${DOMAIN}; default_type text/plain; return 200 "$host via ${DOMAIN}\n"; }' > templates/site.conf.template
docker rm -f lab
docker run -d --rm --name lab --network nginx-lab -e DOMAIN=admin.lab \
  -v "$PWD/templates:/etc/nginx/templates:ro" nginx:1.31.0-alpine-slim
lab-curl -H 'Host: admin.lab' http://lab/
docker exec lab cat /etc/nginx/conf.d/site.conf
```

**Forudsig, test:** Mount nu *både* `templates/` og din gamle `conf.d/` med `:ro` på `/etc/nginx/conf.d`. Hvad sker der ved opstart?

<details><summary>Svar</summary>

Scriptet opdager, at `/etc/nginx/conf.d` er read-only, skriver `ERROR: /etc/nginx/templates exists, but /etc/nginx/conf.d is not writable` i loggen og springer **alle** skabeloner over. nginx starter alligevel, bare med de gamle filer fra `conf.d/`. Der er altså ingen tydelig fejl, kun en linje i `docker logs lab`. Det er grunden til, at `compose.dev.yml` i EdgeAndPlatform fase 7 kun mounter `templates/`.

</details>

**Forudsig, test:** Start uden `-e DOMAIN=...`. Hvad står der i den genererede fil?

<details><summary>Svar</summary>

`${DOMAIN}` står urørt, fordi variablen ikke er sat og derfor ikke kom på whitelisten. nginx fejler så på `server_name ${DOMAIN}`. Det er en tydeligere fejl end en tom streng, men du skal stadig sørge for, at compose giver alle variabler videre. Brug `${VAR:?}` i compose, så du får fejlen allerede dér.

</details>

---

## Trin 13 — De to renderere side om side

**Mål:** at vide, hvornår du bruger hvilken.

Udfyld tabellen selv, ud fra trin 11 og 12, og sammenlign så med svaret:

| | `env-substitution.sh` på hosten | nginx-image ved opstart |
| --- | --- | --- |
| Hvornår kører den? | | |
| Hvor kommer variablerne fra? | | |
| Hvordan undgår den at ødelægge `$host`? | | |
| Kræver ny kørsel ved ændret domæne? | | |
| Bruges i polyhost til | | |

<details><summary>Svar</summary>

| | `env-substitution.sh` på hosten | nginx-image ved opstart |
| --- | --- | --- |
| Hvornår kører den? | når du kører `task startup:bootstrap` | hver gang containeren starter |
| Hvor kommer variablerne fra? | `.env`-filer, indlæst af scriptet | containerens miljø (`environment:` i compose) |
| Hvordan undgår den at ødelægge `$host`? | fast whitelist (eller udledt, når du har lavet trin 11's opgave) | whitelist = alle definerede miljøvariabler |
| Kræver ny kørsel ved ændret domæne? | ja, bootstrap igen | nej, bare genstart |
| Bruges i polyhost til | edge (dev-kopi), fordi certifikater og hosts-filen alligevel kræver bootstrap | web i kundens image (fase 7), fordi polyhost-server ikke kører bootstrap |

</details>

---

## Trin 14 — Afslutning: byg en mini-polyhost i labbet

**Mål:** at samle alt i en model af EdgeAndPlatform fase 3–4, før du gør det i repoet.

Uden at kigge i trinene ovenfor:

1. `web`: nginx med skabeloner i `templates/` (trin 12) og to server-blokke, `admin.lab` og `marketing.lab` (trin 2), der serverer hver sin `index.html` (trin 4) og sender `/api/` videre til `app` med variabel-upstream og `rewrite ... break` (trin 5 og 7).
2. `edge`: nginx foran `web`, der sender alt videre med `Host` og `X-Forwarded-Proto https` (trin 6), har en catch-all med `444` (trin 2) og en `limit_req` (trin 9).
3. Alias på netværket: `web` skal kunne nås som `demo-web` (`docker run --network-alias demo-web ...`).

**Bestået, når:**

```bash
lab-curl -H 'Host: admin.lab'     http://edge/            # admin
lab-curl -H 'Host: marketing.lab' http://edge/            # marketing
lab-curl -H 'Host: admin.lab'     http://edge/api/x | head -12
#   whoami viser: GET /x, Host: admin.lab, X-Forwarded-Proto: https
lab-curl -H 'Host: ukendt.lab'    http://edge/            # ingen svar (444)
docker stop app && lab-curl -H 'Host: admin.lab' -o /dev/null -w '%{http_code}\n' http://edge/api/x   # 502
lab-curl -H 'Host: admin.lab' http://edge/                # virker stadig
```

Så er du klar til [PLAN.EdgeAndPlatform.md](PLAN.EdgeAndPlatform.md).

### Ryd op

```bash
# Containerne fra labbet
docker rm -f lab edge app

# Tag din devcontainer af netværket, ellers nægter Docker at slette det
docker network disconnect nginx-lab polyhost-debian-dev-1
docker network rm nginx-lab

# Hjælpefunktionerne (og fjern dem fra ~/.zshrc, hvis du lagde dem der)
unset -f lab-curl lab-reload lab-logs

# Labbets filer (gitignored, så de har aldrig været i git)
rm -rf development/nginx-lab
```

Tjek, at alt er væk: `docker ps -a --filter network=nginx-lab` og `docker network ls | grep nginx-lab` skal ikke give noget.

---

## Opslag, når du sidder fast

- `nginx -T` (stort T) udskriver hele den indlæste konfiguration med alle includes foldet ud. Det er nginx' svar på `docker compose config`.
- `error_log /dev/stderr debug;` i en server-blok giver meget detaljeret log om, hvilken location der blev valgt. Den er kun nyttig, hvis nginx er bygget med debug, ellers giver `info` det meste.
- Officiel dokumentation, en side per modul: [nginx.org/en/docs](https://nginx.org/en/docs/). De vigtigste er `ngx_http_core_module` (server, location, root, try_files), `ngx_http_proxy_module` og `ngx_http_rewrite_module`.
- `man envsubst` (gettext).
