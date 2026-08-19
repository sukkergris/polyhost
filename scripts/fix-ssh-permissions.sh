#!/usr/bin/env bash
set -Eeuo pipefail

# Fix common SSH permission issues on the current machine user account.
# Default mode is dry-run for safety.

DRY_RUN=1
if [[ "${1:-}" == "--apply" ]]; then
  DRY_RUN=0
elif [[ "${1:-}" == "--dry-run" || "${1:-}" == "" ]]; then
  DRY_RUN=1
else
  echo "Usage: $0 [--dry-run|--apply]" >&2
  exit 2
fi

SSH_DIR="${HOME}/.ssh"

run() {
  if [[ "$DRY_RUN" -eq 1 ]]; then
    echo "[dry-run] $*"
  else
    "$@"
  fi
}

if [[ ! -d "$SSH_DIR" ]]; then
  echo "ERROR: SSH directory not found: $SSH_DIR" >&2
  exit 1
fi

echo "Target: $SSH_DIR"
if [[ "$DRY_RUN" -eq 1 ]]; then
  echo "Mode: dry-run (no changes will be made)"
else
  echo "Mode: apply"
fi

# Directory must be traversable and private.
run chmod 700 "$SSH_DIR"

# Common sensitive files.
for f in config known_hosts authorized_keys; do
  if [[ -f "$SSH_DIR/$f" ]]; then
    run chmod 600 "$SSH_DIR/$f"
  fi
done

# Private keys should be owner-read/write only.
if compgen -G "$SSH_DIR/id_*" > /dev/null; then
  while IFS= read -r key_file; do
    case "$key_file" in
      *.pub|*.cert|*.cert.pub)
        ;;
      *)
        run chmod 600 "$key_file"
        ;;
    esac
  done < <(find "$SSH_DIR" -maxdepth 1 -type f -name 'id_*' | sort)
fi

# Public keys are safe to read by others.
if compgen -G "$SSH_DIR/*.pub" > /dev/null; then
  while IFS= read -r pub_file; do
    run chmod 644 "$pub_file"
  done < <(find "$SSH_DIR" -maxdepth 1 -type f -name '*.pub' | sort)
fi

echo "\nResult preview:"
ls -ld "$SSH_DIR"
find "$SSH_DIR" -maxdepth 1 -type f \( -name 'config' -o -name 'known_hosts' -o -name 'authorized_keys' -o -name 'id_*' -o -name '*.pub' \) -print0 \
  | xargs -0 -r ls -l

if [[ "$DRY_RUN" -eq 1 ]]; then
  echo "\nNo changes were made. Re-run with: $0 --apply"
fi
