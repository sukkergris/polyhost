#!/usr/bin/env bash
set -u

source "$(dirname -- "${BASH_SOURCE[0]}")/../lib-bash/header.sh"

BACKEND_DIR="${PROJECT_ROOT}/backend"

if [[ ! -d "${BACKEND_DIR}" ]]; then
    log::error "Missing backend directory: ${BACKEND_DIR}"
    exit 1
fi

mapfile -d '' TARGET_DIRS < <(
    find "${BACKEND_DIR}" -type d \( -name bin -o -name obj \) -print0
)

if [[ "${#TARGET_DIRS[@]}" -eq 0 ]]; then
    log::ok "No bin or obj directories found under ${BACKEND_DIR}"
    exit 0
fi

log::info "Removing ${#TARGET_DIRS[@]} bin/obj directories under ${BACKEND_DIR}"
rm -rf -- "${TARGET_DIRS[@]}"
log::ok "Cleanup complete"