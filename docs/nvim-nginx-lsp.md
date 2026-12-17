# Intellisense til nginx config i Neovim

Sådan får du completion og hover-dokumentation på nginx-direktiver i Neovim,
også i dine `*.conf.template`-filer. Alle ændringer ligger i dine dotfiles
(`~/dotfiles/nvim/.config/nvim/`), så de følger med til alle dine
devcontainere.

Der skal ingen nye plugins til ud over ét lille hjælpeplugin. Neovim 0.12 kan
selv tale med en language server (`vim.lsp.config` og `vim.lsp.enable`).

## Hvem gør hvad

| Del | Opgave |
| --- | --- |
| `vim.filetype.add` | fortæller Neovim, at `*.conf.template` under `nginx/` er nginx |
| Mason | installerer programmet `nginx-language-server` (et Python-program) |
| mason-tool-installer | sørger for, at Mason installerer det automatisk, også efter en rebuild |
| `vim.lsp.config` / `vim.lsp.enable` | starter serveren, når du åbner en nginx-fil |
| `vim.lsp.completion` | viser forslag, mens du skriver |

lazy.nvim installerer kun plugins (git-repos med Lua). Den installerer ikke
programmer som `nginx-language-server`. Det er derfor, Mason er med.

## Udgangspunkt

Det her har jeg tjekket i din devcontainer:

- `nginx/conf.d/10-admin.conf` og `nginx/includes/*.conf` bliver allerede
  genkendt som `nginx`. Det sker ud fra stien (`*/nginx/*.conf`).
- `nginx/conf.d/10-admin.conf.template` bliver genkendt som `conf`. Det er
  netop de filer, du redigerer.
- Der er ingen LSP sat op. `lua/plugins/nvim-lspconfig.lua` indeholder kun
  easy-dotnet, selvom filen hedder noget andet.
- Din nvim-treesitter (`master`) har ingen nginx-parser. Neovims indbyggede
  nginx-syntax klarer farverne.

Tjek selv, hvilken filtype en fil får: åbn den, og skriv `:set filetype?`.

## Trin 1: Lær Neovim, at templates er nginx

Tilføj nederst i `lua/config/options.lua`:

```lua
-- nginx config templates (rendered by envsubst) are still nginx
vim.filetype.add({
  pattern = { [".*/nginx/.*%.conf%.template"] = "nginx" },
})
```

Mønsteret er et Lua-pattern, ikke et regex. `%.` betyder et rigtigt punktum,
og `.*` betyder hvad som helst.

**Tjek:** genstart Neovim, åbn `nginx/conf.d/10-admin.conf.template`, og kør
`:set filetype?`. Der skal stå `filetype=nginx`, og farverne skal ligne dem i
`10-admin.conf`.

## Trin 2: Installér language serveren automatisk

Lav en ny fil, `lua/plugins/mason-tools.lua`:

```lua
-- Installs command-line tools through Mason on startup, so they come back
-- after a devcontainer rebuild (~/.local/share/nvim is not on a volume).
return {
  "WhoIsSethDaniel/mason-tool-installer.nvim",
  dependencies = { "williamboman/mason.nvim" },
  opts = {
    ensure_installed = { "nginx-language-server" },
  },
}
```

lazy.nvim finder selv filen, fordi `lua/config/lazy.lua` importerer alt i
`lua/plugins/`.

**Tjek:** genstart Neovim. lazy.nvim installerer pluginet, og bagefter går
Mason i gang med serveren. Det tager lidt tid første gang. Kør `:Mason` og se,
at `nginx-language-server` står under "Installed". Fra en shell kan du tjekke:

```bash
ls ~/.local/share/nvim/mason/bin/
# nginx-language-server
```

Mason lægger sin `bin`-mappe først i `PATH` inde i Neovim, så Neovim kan finde
programmet uden mere opsætning.

## Trin 3: Start serveren for nginx-filer

Lav en ny fil, `lua/config/lsp.lua`:

```lua
-- Language servers, using Neovim's built-in LSP client (0.11+).

vim.lsp.config("nginx_language_server", {
  cmd = { "nginx-language-server" },
  filetypes = { "nginx" },
  root_markers = { ".git" },
})
vim.lsp.enable("nginx_language_server")

-- Show completion while typing for any server that supports it
vim.api.nvim_create_autocmd("LspAttach", {
  callback = function(ev)
    local client = vim.lsp.get_client_by_id(ev.data.client_id)
    if client and client:supports_method("textDocument/completion") then
      vim.lsp.completion.enable(true, client.id, ev.buf, { autotrigger = true })
    end
  end,
})
```

Indlæs den fra `init.lua`, efter `config.lazy`, så Mason allerede har sat
`PATH`:

```lua
require('config.options')
require('config.lazy')
require('config.lsp')
require('config.keymaps')
```

- `vim.lsp.config` beskriver serveren: hvilket program der skal startes, og
  hvilke filtyper den skal bruges til.
- `vim.lsp.enable` slår den til. Neovim starter den selv, første gang du åbner
  en fil med filtypen `nginx`.
- `root_markers` fortæller, hvor projektet starter. Neovim leder opad efter
  `.git`.

## Trin 4: Prøv det

Åbn `nginx/conf.d/10-admin.conf.template`, og prøv:

1. `:checkhealth vim.lsp` viser `nginx_language_server` under aktive klienter.
2. Stil cursoren på et direktiv, fx `proxy_pass`, og tryk `K`. Så skulle der
   komme et vindue med dokumentation.
3. Gå i insert mode på en ny linje, og skriv `proxy_`. Så skulle der komme
   forslag. Kommer de ikke af sig selv, så prøv `<C-x><C-o>`.

## Trin 5: Commit dine dotfiles

```bash
cd ~/dotfiles
git add nvim/.config/nvim/init.lua \
        nvim/.config/nvim/lua/config/options.lua \
        nvim/.config/nvim/lua/config/lsp.lua \
        nvim/.config/nvim/lua/plugins/mason-tools.lua \
        nvim/.config/nvim/lazy-lock.json
git commit -m "nvim: nginx language server through Mason and built-in LSP"
git push
```

`lazy-lock.json` er med, fordi lazy.nvim skriver det nye plugin ind i den.

## Fejlfinding

| Symptom | Sådan undersøger du det |
| --- | --- |
| Ingen farver i `.conf.template` | `:set filetype?`. Står der ikke `nginx`, så passer mønsteret i trin 1 ikke med stien. |
| `:Mason` viser en fejl ved installation | `:MasonLog`. Mason bruger `python3 -m venv`, som virker i din devcontainer (tjekket). |
| `checkhealth` viser ingen klient | Tjek filtypen. Kør så `:lua print(vim.fn.exepath("nginx-language-server"))`. Er resultatet tomt, kan Neovim ikke finde programmet. |
| Serveren starter, men går ned | `:lua vim.cmd.edit(vim.lsp.log.get_filename())` åbner LSP-loggen. |
| Rødt under `${ADMIN_DOMAIN}` | Forventet. Serveren kender ikke envsubst-variabler, så den kan klage over linjer i templates. Dine renderede `.conf`-filer er det, nginx ser. |

## Grænser

`nginx-language-server` kan completion og hover på direktiver. Den kender ikke
dine includes på tværs af filer, og den kan ikke validere config, som nginx
selv kan. Brug stadig `nginx -t` som den endelige test:

```bash
docker exec polyhost-debian-nginx-1 nginx -t
```
