#!/usr/bin/env bash
# Runs once per container creation (devcontainer.json postCreateCommand).
set -u

git config --global --add safe.directory "$PWD"

# VS Code forwards the host SSH agent automatically; only seed GitHub's host key.
mkdir -p "$HOME/.ssh"
chmod 700 "$HOME/.ssh"
if ! ssh-keygen -F github.com >/dev/null 2>&1; then
  ssh-keyscan -t ed25519 github.com >>"$HOME/.ssh/known_hosts" 2>/dev/null || true
  chmod 644 "$HOME/.ssh/known_hosts" 2>/dev/null || true
fi

bash "$PWD/.devcontainer/scripts/install-global-npm-tools.sh" || echo "WARNING: npm tools install failed" >&2

# Trust mkcert's root CA so curl to the dev domains works without -k.
bash "$PWD/.devcontainer/scripts/trust-dev-ca.sh" || echo "WARNING: mkcert root CA not installed (see docs/devcontainer-networking.md)" >&2

# Shared agent instructions: every harness points at ~/Code/agent-memory/AGENTS.md.
mkdir -p "$HOME/.claude" "$HOME/.gemini" "$HOME/.codex"
for f in "$HOME/.claude/CLAUDE.md" "$HOME/.gemini/GEMINI.md"; do
  grep -qs agent-memory/AGENTS.md "$f" || echo "@~/Code/agent-memory/AGENTS.md" >>"$f"
done
ln -sf "$HOME/Code/agent-memory/AGENTS.md" "$HOME/.codex/AGENTS.md"
