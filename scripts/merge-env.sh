#!/usr/bin/env bash

set -u
# Load shared bash utilities
# shellcheck source=/dev/null
source "$(dirname "${BASH_SOURCE[0]}")/../lib-bash/header.sh"

ENV_DIR="$PROJECT_ROOT/env"
OUT="$ENV_DIR/env.generated"

echo "# Auto-generated" > "$OUT"

declare -A seen_keys

MAX_DEPTH=4

process_dir() {
  local dir="$1"
  local depth="${2:-1}"

  for f in "$dir"/*.env; do
    # Skip if no files match
    [ -e "$f" ] || continue

    # Skip the generated file
    if [[ "$f" == "$OUT" ]]; then
      continue
    fi

    log::info "Processing $f"

    while IFS='=' read -r key _; do
      # Skip empty lines and comments
      [[ -z "$key" || "$key" =~ ^# ]] && continue

      # Detect duplicate keys
      if [[ -n "${seen_keys[$key]+x}" ]]; then
        log::error "Duplicate key '$key' found in file: $f"
        log::error "       Previously defined in: ${seen_keys[$key]}"
        exit 1
      fi

      seen_keys[$key]="$f"
    done < "$f"

    # Append file contents to output
    cat "$f" >> "$OUT"
    echo "" >> "$OUT"
  done

  # Recurse into subdirectories
  for d in "$dir"/*/; do
    [ -d "$d" ] || continue

    if (( depth >= MAX_DEPTH )); then
      log::error "Directory nesting exceeds maximum depth of $MAX_DEPTH levels: $d"
      exit 1
    fi

    process_dir "${d%/}" $((depth + 1))
  done
}

process_dir "$ENV_DIR" 1

log::ok "Generated $OUT"
