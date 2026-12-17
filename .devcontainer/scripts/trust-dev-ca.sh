#!/usr/bin/env bash
# Installs mkcert's root CA (exported by scripts/bootstrap-development.sh on
# the host) into this devcontainer's system trust store, so curl & co. trust
# the dev certs nginx serves. Idempotent: safe to run again any time.
#
# Only the public rootCA.pem is ever used here. rootCA-key.pem stays on the host.
set -u

workspace="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd)"
src="$workspace/development/mkcert/rootCA.pem"
dest="/usr/local/share/ca-certificates/mkcert-dev.crt"

if [[ ! -f "$src" ]]; then
  echo "trust-dev-ca: $src not found." >&2
  echo "trust-dev-ca: run 'task startup:bootstrap' on the host, then 'task startup:trust-ca' here." >&2
  exit 1
fi

if cmp -s "$src" "$dest"; then
  echo "trust-dev-ca: mkcert root CA already trusted."
  exit 0
fi

sudo install -m 0644 "$src" "$dest" &&
  sudo update-ca-certificates >/dev/null 2>&1 &&
  echo "trust-dev-ca: mkcert root CA installed."
