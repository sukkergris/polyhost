# Se hvornår dotfiles bliver installeret

Sådan finder du ud af, hvornår VS Code installerede dine dotfiles i din
devcontainer, og om det lykkedes. Kør alle kommandoer i en terminal inde i din
devcontainer.

## Forudsætninger

- Dine dotfiles er sat op med `dotfiles.repository` i VS Code.
- Dit install script skriver selv en log til
  `~/.devcontainer/logging/install.log`. Det gør VS Code ikke for dig. Bruger
  dit script en anden sti, så ret den i kommandoerne. Se
  [Få dit install script til at logge](#få-dit-install-script-til-at-logge).

Tidspunkterne er i UTC. Læg 1 time til for dansk vintertid og 2 timer til for
dansk sommertid.

## 1. Find starttidspunktet

```bash
grep "install started" ~/.devcontainer/logging/install.log
```

Eksempel:

```text
dotfiles install started: 2026-12-11T11:23:42+00:00
```

`+00:00` betyder UTC. Nye kørsler tilføjes nederst i filen, så du får én linje
pr. kørsel.

## 2. Se, om det lykkedes

```bash
tail -n 5 ~/.devcontainer/logging/install.log
```

| Nederst i loggen          | Betydning                                    |
| ------------------------- | -------------------------------------------- |
| `finished successfully`   | Alt gik godt                                 |
| `finished with N error(s)`| Find linjer med `✗` længere oppe             |
| Ingen af delene           | Kørslen blev afbrudt eller er stadig i gang  |

Linjer med `debconf: unable to initialize frontend` er harmløse. De betyder
bare, at `apt` ikke har en terminal at stille spørgsmål i.

## 3. Find sluttidspunktet

Loggen skriver ikke, hvornår den er færdig, men det kan du se på, hvornår filen
sidst blev ændret:

```bash
stat -c '%y' ~/.devcontainer/logging/install.log
```

## Hvis loggen mangler

Så nåede dit install script sandsynligvis aldrig at starte. Tjek, om VS Code
forsøgte:

```bash
ls -l --time-style=full-iso ~/.devcontainer/.dotfilesMarker
```

- **Filen findes:** VS Code begyndte, men `git clone` eller opstarten af dit
  install script fejlede sandsynligvis. Filen beviser ikke, at noget lykkedes.
- **Filen mangler:** VS Code forsøgte slet ikke. Tjek dine `dotfiles.*`
  settings.

For at se selve fejlen: tryk `F1` i VS Code, og vælg
**Dev Containers: Show Container Log**.

## Efter et rebuild

Alt i `~` inde i din devcontainer forsvinder ved et rebuild, medmindre det
ligger på et volume. Det gælder også:

- `~/.devcontainer/logging/install.log`
- `~/.vscode-server/data/Machine/settings.json`

Læg derfor dine `dotfiles.*` settings på din host. På Linux er det i
`~/.config/Code/User/settings.json`:

```json
{
  "dotfiles.repository": "git@github.com:<bruger>/<repo>.git",
  "dotfiles.installCommand": "<install script>"
}
```

## Få dit install script til at logge

Indsæt dette øverst i dit install script (kræver bash):

```bash
LOG_FILE="$HOME/.devcontainer/logging/install.log"
mkdir -p "$(dirname "$LOG_FILE")"
exec > >(tee -a "$LOG_FILE") 2>&1

echo "dotfiles install started: $(date -Iseconds)"
```

Slut scriptet med en linje, der viser, at det nåede hele vejen:

```bash
echo "Dotfiles installation finished successfully."
```
