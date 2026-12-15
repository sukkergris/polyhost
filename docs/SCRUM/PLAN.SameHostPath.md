# PLAN: Samme sti i devcontaineren som på hosten

Status: færdig
Dato: 2026-12-14, verificeret 2026-12-15

Dette dokument beskriver, hvorfor repoet skal mountes på **samme absolutte sti** i devcontaineren som på hosten, hvad der allerede er gjort, og hvad der mangler. Når det er færdigt, er afsnit 2.5 i [PLAN.EdgeAndPlatform.md](PLAN.EdgeAndPlatform.md) ikke længere nødvendigt.

---

## 1. Problemet

Devcontaineren bruger featuren `docker-outside-of-docker`. `docker`-kommandoen kører i devcontaineren, men den taler med **hostens** daemon. Stier i compose-filer bliver gjort absolutte af compose (i devcontaineren), men daemonen leder efter dem **på hosten**.

| Repo mountet på | Compose regner `../../nginx` ud til | Findes på hosten? |
|---|---|---|
| `/xyz` (før) | `/xyz/nginx` | ❌ Docker opretter en tom mappe, og nginx starter uden konfiguration |
| `/home/theodor/Code/polyhost/polyhost` (nu) | `/home/theodor/Code/polyhost/polyhost/nginx` | ✅ |

Med samme sti virker **relative** stier i compose ens, uanset om compose kører på hosten eller i devcontaineren. Du behøver ingen `${LOCAL_WORKSPACE_FOLDER}`-variabler i hver stack.

**Bemærk:** Absolutte stier i `.env` er stadig altid hostens stier.

---

## 2. Begreber

### 2.1 `workspaceMount` virker ikke med compose

`workspaceMount` i `devcontainer.json` virker kun for devcontainere, der bygger på et image eller en Dockerfile, f.eks. `host-replica` i polyhost-server. Med `dockerComposeFile` bliver `workspaceMount` **ignoreret uden fejl**. Mounten skal stå i compose-filen ([d-c.yml](../../.devcontainer/debian/d-c.yml)).

`workspaceFolder` virker derimod fint med compose. Den bestemmer kun, hvilken mappe VS Code åbner.

### 2.2 Compose kender ikke `${localWorkspaceFolder}`

Den variabel findes kun i `devcontainer.json`. Compose kan selv gøre **kilden** (`../..`) absolut, men **målet** skal du skrive. Derfor står værtens sti i [.env](../../.devcontainer/debian/.env) som `WORKSPACE_DIR`. Den fil læses både, når VS Code starter compose fra hosten, og når du kører compose inde fra containeren.

Prisen er, at stien er hardcodet. Det er fint, så længe `thinkpad` og `tardis` har samme layout. Hvis en anden kloner repoet et andet sted, skal de rette én linje.

### 2.3 To ting skal matche

`WORKSPACE_DIR` i `.env` og den mappe, du åbner i VS Code (`${localWorkspaceFolder}`), skal være **præcis** den samme sti, også store og små bogstaver. Ellers åbner VS Code en tom mappe.

---

## 3. Status lige nu

Konfigurationen er på plads, og verifikationen i afsnit 4 er gennemført.

- [x] `workspaceFolder` er `${localWorkspaceFolder}` i [devcontainer.json](../../.devcontainer/debian/devcontainer.json), og `workspaceMount` er fjernet (afsnit 2.1)
- [x] `containerEnv` med `/root`-stier er fjernet. Den var kopieret fra polyhost-server, hvor man er `root`, og ville have overskrevet `GH_CONFIG_DIR` i d-c.yml.
- [x] `dev` i [d-c.yml](../../.devcontainer/debian/d-c.yml) mounter `../..` på `${WORKSPACE_DIR:?...}`
- [x] `playwright` i d-c.yml bruger `${WORKSPACE_DIR}` i stedet for `/xyz`. Servicen bliver lavet om i [PLAN.NightlySsg.md](PLAN.NightlySsg.md).
- [x] `WORKSPACE_DIR=/home/theodor/Code/polyhost/polyhost` i [.env](../../.devcontainer/debian/.env), med en kommentar om, at den skal matche mappen i VS Code
- [x] [post-create.sh](../../.devcontainer/scripts/post-create.sh) bruger `"$PWD"` i stedet for `/xyz`
- [x] `theodor` er tilføjet til cSpell

Valgfrit: Vil du have `.claude.json` med i volumet, så login overlever en rebuild, så sæt `CLAUDE_CONFIG_DIR: /home/container-user/.claude` under `environment:` i d-c.yml.

---

## 4. Verificér

Før rebuild, fra hosten:

```bash
docker compose -f .devcontainer/debian/d-c.yml config | grep -A3 'type: bind' | head -4
# source og target skal være ens
```

Så **Rebuild Container** (ikke bare reopen; mounts sættes ved oprettelse). Inde i containeren:

```bash
pwd
# /home/theodor/Code/polyhost/polyhost
git status                 # ingen "dubious ownership"-fejl
gh auth status             # login virker stadig
docker compose -f .devcontainer/debian/d-c.yml config | grep -A3 'type: bind' | head -4
# samme source/target som fra hosten
```

---

## 5. Hvad du kan nu, og én fælde

**Nu muligt:** `docker compose ... up` på en enkelt stack inde fra devcontaineren, f.eks. `stacks/edge/compose.yml`, når edge/platform-opdelingen er lavet.

**Fælde:** Kør ikke `docker compose -f .devcontainer/debian/d-c.yml up` uden servicenavn inde fra devcontaineren. Den omfatter også `dev`, altså containeren du sidder i. Ser compose en ændret konfiguration, genskaber den `dev`, og din session ryger. Navngiv servicen:

```bash
docker compose -f .devcontainer/debian/d-c.yml up -d nginx
```

Problemet forsvinder, når stacks er delt op, fordi `edge` og `platform` ikke indeholder `dev`.

---

## Hvornår du er færdig

- [x] Konfigurationen i afsnit 3 er lavet
- [x] Verifikationen i afsnit 4 er gennemført efter rebuild (2026-12-15). `gh auth status` er ikke testet, fordi der endnu ikke er logget ind i volumet `polyhost-gh`. Kør `gh auth login` én gang, når du får brug for det.
- [x] Afsnit 2.5 i [PLAN.EdgeAndPlatform.md](PLAN.EdgeAndPlatform.md) er opdateret: "kør `up` fra hosten" gælder ikke længere
- [x] [CLAUDE.md](../../CLAUDE.md) siger ikke længere, at repoet mountes på `/xyz`
