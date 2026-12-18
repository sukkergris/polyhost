# Hvorfor `mkdir` og `chmod 700` i Dockerfile

I [Dockerfile.polyhost](../.devcontainer/debian/Dockerfile.polyhost) slutter
FreeHand-installationen med:

```dockerfile
  && mkdir -p "$HOME/.freehand" && chmod 700 "$HOME/.freehand"
```

og i [d-c.yml](../.devcontainer/debian/d-c.yml) mountes et named volume samme
sted:

```yaml
      - polyhost-freehand:/home/container-user/.freehand
```

De to linjer hører sammen. Her er en gennemgang af, hvorfor linjen i
Dockerfile er nødvendig, og hvad `700` betyder.

## Kort fortalt

- `mkdir` sørger for, at `container-user` ejer mappen. Uden den ejer `root`
  volumen, og FreeHand kan ikke gemme noget.
- `chmod 700` sørger for, at kun `container-user` kan læse mappen. Den
  indeholder din API-nøgle (`auth.json`).
- Begge dele virker kun, fordi Docker kopierer mappen fra image ind i volumen,
  første gang volumen bruges.

## Trin for trin: hvad sker der ved første start

### 1. Image bygges

`RUN`-linjen kører som `container-user` (linjen `USER container-user` står
lige over). Derfor:

1. `mkdir -p "$HOME/.freehand"` opretter `/home/container-user/.freehand`.
   Mappen ejes af den bruger, der kører kommandoen, altså `container-user`
   (UID 1000).
2. Den nye mappe får rettighederne `755` (`drwxr-xr-x`). Det kommer af
   standard-umask `022`, som fjerner skriveretten for gruppe og andre.
3. `chmod 700 "$HOME/.freehand"` ændrer det til `drwx------`.

Mappen er nu en del af image, tom, ejet af `container-user`, med `700`.

### 2. Compose opretter volumen

Første gang du starter devcontaineren, findes volumen
`polyhost-debian_polyhost-freehand` ikke. Compose opretter det, og det er tomt.

### 3. Docker kopierer mappen fra image ind i volumen

Når et **tomt named volume** mountes på en sti, der **findes i image**,
kopierer Docker indholdet af den sti ind i volumen. Docker kopierer også
mappens **ejer og rettigheder**. Det kaldes ofte "copy-up".

Volumen ejes derfor af `container-user` og har `700`, præcis som mappen i image.

### 4. FreeHand skriver sine filer

`freehand login` skriver `auth.json`, `config.json`, `sessions/` osv. ind i
volumen. Det virker, fordi `container-user` ejer mappen.

### 5. Rebuild

Når du rebuilder devcontaineren, smides containeren væk, men volumen bliver.
Det nye mount får det gamle indhold, så du er stadig logget ind. Det er hele
formålet med volumen.

## Hvad går galt uden `mkdir`

Hvis stien **ikke findes i image**, har Docker intet at kopiere. Så opretter
Docker selv mount-punktet, og det gør Docker som `root`:

```text
drwxr-xr-x root root /home/container-user/.freehand
```

Følgen:

1. `container-user` må læse mappen, men ikke skrive i den (`r-x` for andre).
2. `freehand login` fejler med `Permission denied`, når den vil gemme
   `auth.json`.
3. Du kan ikke rette det med `chmod` inde fra containeren, for du ejer ikke
   mappen. Det kræver `sudo chown`, og det skal gøres igen, hvis volumen
   bliver slettet og oprettet på ny.

`mkdir` i Dockerfile undgår alt det, fordi copy-up så tager ejeren fra image.

### Hvorfor de andre volumes virker uden en tilsvarende linje

`.claude`, `.aider`, `.cline`, `.gemini` og `.gh` har ikke en `mkdir`-linje i
denne Dockerfile. Base image (`isuperman/polyhost-devcontainer`) opretter dem
allerede som `container-user`. Det kan du se med:

```sh
ls -ld ~/.claude ~/.aider ~/.cline ~/.gemini ~/.gh
```

De står som `drwxr-xr-x container-user container-user`. FreeHand er ikke med i
base image, så her må vi selv oprette mappen.

## Hvad `700` betyder

### De tre cifre

Rettigheder i Linux skrives som tre cifre i oktal. Hvert ciffer gælder for en
gruppe af brugere:

| Ciffer | Gælder for | I `700` |
| --- | --- | --- |
| 1. | ejeren (`u`, user) | `7` |
| 2. | filens gruppe (`g`, group) | `0` |
| 3. | alle andre (`o`, others) | `0` |

### Hvert ciffer er en sum

Hvert ciffer er summen af tre rettigheder:

| Værdi | Bogstav | På en fil | På en mappe |
| --- | --- | --- | --- |
| 4 | `r` | læse indholdet | se, hvilke filer der er (`ls`) |
| 2 | `w` | ændre indholdet | oprette, omdøbe og slette filer i den |
| 1 | `x` | køre filen som program | gå ind i mappen og nå filerne i den (`cd`, åbne en fil via stien) |

Så:

- `7` = 4 + 2 + 1 = `rwx`: alt.
- `5` = 4 + 1 = `r-x`: læse og gå ind, ikke skrive.
- `0` = `---`: intet.

### `700` læst i alt

`700` = `rwx------`, som `ls -l` viser som `drwx------` (`d` betyder mappe):

- **Ejeren** (`container-user`) må alt.
- **Gruppen** må intet.
- **Alle andre** må intet, heller ikke se, hvilke filer der er i mappen.

### Sammenligning

| Tal | Vises som | Bruges til |
| --- | --- | --- |
| `755` | `rwxr-xr-x` | almindelige mapper: alle må læse, kun ejeren må skrive |
| `700` | `rwx------` | private mapper, fx `~/.ssh`, `~/.gnupg` og her `~/.freehand` |
| `644` | `rw-r--r--` | almindelige filer |
| `600` | `rw-------` | hemmelige filer, fx `~/.ssh/id_ed25519` og `~/.freehand/auth.json` |

En mappe til hemmeligheder skal have `x` for ejeren (ellers kan ejeren ikke
nå filerne), derfor `700` og ikke `600`. En fil med en nøgle skal ikke køres
som program, derfor `600` og ikke `700`.

FreeHand sætter selv `auth.json` til `600`. `chmod 700` på mappen beskytter
også de filer, FreeHand ikke låser, fx `config.json` og `sessions/` med dine
samtaler.

## Hvor meget beskytter det egentlig

Vær ærlig over for dig selv om, hvad `700` gør:

- Din hjemmemappe `/home/container-user` er allerede `700`. I dag kan andre
  brugere i containeren altså ikke nå `~/.freehand` alligevel. `chmod 700` er
  et ekstra lag, der stadig holder, hvis hjemmemappen en dag får andre
  rettigheder, eller hvis volumen mountes et andet sted, fx i en anden
  container.
- Det beskytter **ikke** mod `root`, hverken i containeren eller på værten. På
  værten ligger volumen under `/var/lib/docker/volumes/`, og alle med adgang
  til Docker kan læse det. `container-user` er med i gruppen `docker`, så en
  proces i din devcontainer kan i praksis nå det via Docker.

## Faldgrube: copy-up sker kun én gang

Docker kopierer kun fra image, når volumen er **tomt**. Bagefter rører Docker
ikke ejer og rettigheder igen. Det betyder:

- Hvis volumen blev oprettet, før `mkdir`-linjen kom i Dockerfile, er det
  stadig ejet af `root`. En rebuild retter det ikke.
- Ændrer du senere rettighederne i Dockerfile, gælder det kun for nye volumes.

Sådan retter du et eksisterende volume:

```sh
# Inde i devcontaineren:
sudo chown container-user:container-user ~/.freehand
chmod 700 ~/.freehand
```

Eller slet volumen, så det oprettes på ny ved næste start (dit FreeHand-login
og dine sessions forsvinder):

```sh
# På værten, med devcontaineren stoppet:
docker volume rm polyhost-debian_polyhost-freehand
```

Copy-up gælder kun for named volumes. Et bind mount (en sti fra værten, fx
`./data:/data`) bliver aldrig fyldt fra image. Her ser du altid værtens mappe
med værtens ejer.

## Tjek det selv

Efter en rebuild:

```sh
ls -ld ~/.freehand          # forventet: drwx------ container-user container-user
stat -c '%a %U' ~/.freehand # forventet: 700 container-user
mount | grep freehand       # viser, at stien nu er et mount
ls -l ~/.freehand/auth.json # forventet: -rw------- efter freehand login
```

Står der `root` i de to første linjer, er volumen oprettet før `mkdir`-linjen.
Se faldgruben ovenfor.
