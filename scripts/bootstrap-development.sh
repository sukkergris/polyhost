#!/usr/bin/env bash
set -u

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"

# shellcheck source=/dev/null
. "$SCRIPT_DIR/../lib-bash/header.sh"

load_module "env-substitution"

ENV_FILES="${PROJECT_ROOT}/env"

process_templates "${PROJECT_ROOT}/nginx" "${ENV_FILES}"

cert_dir="$PROJECT_ROOT"/nginx/ssl

create_dummy_cert "${cert_dir}"
create_selfsigned_cert "$DOMAIN" "356" "${cert_dir}"

trust_dev_cert "$PROJECT_ROOT/nginx/ssl/$DOMAIN.crt" "$DOMAIN"

# shellcheck source=/dev/null
# shellcheck disable=SC2153
. "${SCRIPTS_DIR}/add-to-hosts.sh"
