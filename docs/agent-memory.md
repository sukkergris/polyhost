# Agent-memory i devcontainers

Alle Theodors AI-agenter deler hukommelse og instruks via `~/Code/agent-memory`
(privat repo `sukkergris/agent-memory`, synkroniseret med `gSa`).

- **Mount:** hostens `~/Code/agent-memory` bind-mountes til `~/Code/agent-memory`
  i containeren, så stien er ens overalt.
- **Instruks:** `post-create.sh` peger Claude (`CLAUDE.md`), agy/Gemini
  (`GEMINI.md`) og Codex (`AGENTS.md`) på den fælles `AGENTS.md`.
- **Config-volumes** (`.claude`, `.gemini`, ...) er stadig ét pr. projekt.

## Genbrugelig prompt

Kopiér prompten ind i en agent i et andet projekt for at sætte det samme op dér:

```
Sæt fælles agent-memory op i dette projekts devcontainer.

1. Find devcontainerens config (.devcontainer/**: devcontainer.json og evt.
   compose-fil) og containerbrugerens home (fx /home/container-user eller /root).
2. Tilføj et bind-mount fra hostens ~/Code/agent-memory til
   <container-home>/Code/agent-memory:
   - compose:            - ${HOME}/Code/agent-memory:<container-home>/Code/agent-memory
   - devcontainer.json:  "source=${localEnv:HOME}/Code/agent-memory,target=<container-home>/Code/agent-memory,type=bind"
3. Tilføj denne blok til post-create-scriptet (opret et, hvis der ikke er
   noget postCreateCommand):

   # Shared agent instructions: every harness points at ~/Code/agent-memory/AGENTS.md.
   mkdir -p "$HOME/.claude" "$HOME/.gemini" "$HOME/.codex"
   for f in "$HOME/.claude/CLAUDE.md" "$HOME/.gemini/GEMINI.md"; do
     grep -qs agent-memory/AGENTS.md "$f" || echo "@~/Code/agent-memory/AGENTS.md" >>"$f"
   done
   ln -sf "$HOME/Code/agent-memory/AGENTS.md" "$HOME/.codex/AGENTS.md"

4. Brug ét named volume pr. projekt til værktøjs-config (.claude, .gemini, .gh,
   ...). Del dem aldrig mellem projekter.
5. Kopiér denne fil til projektets docs/agent-memory.md.
6. Vis diff og spørg, før du committer. Sig til, at containeren skal rebuildes.
```
