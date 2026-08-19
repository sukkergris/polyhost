#!/usr/bin/env bash
set -u

# shellcheck source=/dev/null
source "$(dirname -- "${BASH_SOURCE[0]}")/../lib-bash/header.sh"

ROOT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
SOURCE_ENV_FILE="${1:-${ROOT_DIR}/.env}"
DEVCONTAINER_ENV_FILE="${ROOT_DIR}/.devcontainer/devmachine/.env"

read_value() {
    local file="$1"
    local key="$2"
    local line

    line="$(grep -E "^${key}=" "$file" | tail -n 1 || true)"
    if [[ -z "$line" ]]; then
        printf ''
        return 0
    fi

    printf '%s' "${line#*=}"
}

upsert_key() {
    local file="$1"
    local key="$2"
    local value="$3"
    local tmp

    tmp="$(mktemp)"

    awk -v key="$key" -v value="$value" '
        BEGIN { written = 0 }
        $0 ~ "^" key "=" {
            if (written == 0) {
                print key "=" value
                written = 1
            }
            next
        }
        { print }
        END {
            if (written == 0) {
                print key "=" value
            }
        }
    ' "$file" > "$tmp"

    mv "$tmp" "$file"
}

if [[ ! -f "$SOURCE_ENV_FILE" ]]; then
    log::error "Source env file not found: $SOURCE_ENV_FILE"
    exit 1
fi

ALL_HOSTNAMES="$(read_value "$SOURCE_ENV_FILE" ALL_HOSTNAMES)"
if [[ -z "$ALL_HOSTNAMES" ]]; then
    log::error "ALL_HOSTNAMES is missing in $SOURCE_ENV_FILE"
    exit 1
fi

IFS=',' read -r PRIMARY_HOSTNAME WWW_HOSTNAME SQUIDEX_HOSTNAME _EXTRA <<< "$ALL_HOSTNAMES"

if [[ -z "${PRIMARY_HOSTNAME:-}" || -z "${WWW_HOSTNAME:-}" || -z "${SQUIDEX_HOSTNAME:-}" ]]; then
    log::error "ALL_HOSTNAMES must contain at least 3 comma-separated values"
    log::error "Expected: primary,www,squidex"
    exit 1
fi

PRIMARY_HOSTNAME="${PRIMARY_HOSTNAME## }"
WWW_HOSTNAME="${WWW_HOSTNAME## }"
SQUIDEX_HOSTNAME="${SQUIDEX_HOSTNAME## }"

if [[ ! -f "$DEVCONTAINER_ENV_FILE" ]]; then
    printf '# Devcontainer compose environment\n' > "$DEVCONTAINER_ENV_FILE"
fi

upsert_key "$SOURCE_ENV_FILE" PRIMARY_HOSTNAME "$PRIMARY_HOSTNAME"
upsert_key "$SOURCE_ENV_FILE" WWW_HOSTNAME "$WWW_HOSTNAME"
upsert_key "$SOURCE_ENV_FILE" SQUIDEX_HOSTNAME "$SQUIDEX_HOSTNAME"

upsert_key "$DEVCONTAINER_ENV_FILE" ALL_HOSTNAMES "$ALL_HOSTNAMES"
upsert_key "$DEVCONTAINER_ENV_FILE" PRIMARY_HOSTNAME "$PRIMARY_HOSTNAME"
upsert_key "$DEVCONTAINER_ENV_FILE" WWW_HOSTNAME "$WWW_HOSTNAME"
upsert_key "$DEVCONTAINER_ENV_FILE" SQUIDEX_HOSTNAME "$SQUIDEX_HOSTNAME"

log::ok "Synced hostnames from ALL_HOSTNAMES"
log::info "PRIMARY_HOSTNAME=$PRIMARY_HOSTNAME"
log::info "WWW_HOSTNAME=$WWW_HOSTNAME"
log::info "SQUIDEX_HOSTNAME=$SQUIDEX_HOSTNAME"
