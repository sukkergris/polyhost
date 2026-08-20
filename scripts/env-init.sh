#!/usr/bin/env bash
set -u

# shellcheck source=/dev/null

source "$(dirname -- "${BASH_SOURCE[0]}")/../lib-bash/header.sh"

ENV_DIR="$(dirname -- "${BASH_SOURCE[0]}")/../env"

mkdir -p "${ENV_DIR}"

MONGO_ENV="${ENV_DIR}/mongo.env"
if [[ ! -f "${MONGO_ENV}" ]]; then
    cat > "${MONGO_ENV}" <<EOF
# Optional Mongo root credentials for local development
# MONGO_INITDB_ROOT_USERNAME=
# MONGO_INITDB_ROOT_PASSWORD=
# MONGO_INITDB_DATABASE=squidex
EVENTSTORE__MONGODB__CONFIGURATION=mongodb://mongo
STORE__MONGODB__CONFIGURATION=mongodb://mongo
EOF
    log::info "Created ${MONGO_ENV}"
else
    log::info "${MONGO_ENV} already exists, skipping."
fi

SQUIDEX_ENV="${ENV_DIR}/squidex.env"
if [[ ! -f "${SQUIDEX_ENV}" ]]; then
    cat > "${SQUIDEX_ENV}" <<EOF
URLS__BASEURL=
IDENTITY__ALLOWHTTPSCHEME=false
IDENTITY__ADMINEMAIL=
IDENTITY__ADMINPASSWORD=
ASPNETCORE_URLS=http://+:5000
ASSETS__MAXSIZE=209715200
EOF
    log::info "Created ${SQUIDEX_ENV}"
else
    log::info "${SQUIDEX_ENV} already exists, skipping."
fi

APP_ENV="${ENV_DIR}/app.env"
if [[ ! -f "${APP_ENV}" ]]; then
    printf 'VERSION=\n' > "${APP_ENV}"
    log::info "Created ${APP_ENV}"
else
    log::info "${APP_ENV} already exists, skipping."
fi

NGINX_ENV="${ENV_DIR}/nginx.env"
if [[ ! -f "${NGINX_ENV}" ]]; then
    cat > "${NGINX_ENV}" <<EOF
DOMAIN=

# Optional nginx/runtime overrides
# NGINX_HTTP_PORT=8080
# NGINX_HTTPS_PORT=8443
# NGINX_LOGGING_DRIVER=json-file
# ASSETS__MAXSIZE=209715200
EOF
    log::info "Created ${NGINX_ENV}"
else
    log::info "${NGINX_ENV} already exists, skipping."
fi

LETSENCRYPT_ENV="${ENV_DIR}/letsencrypt.env"
if [[ ! -f "${LETSENCRYPT_ENV}" ]]; then
    cat > "${LETSENCRYPT_ENV}" <<EOF
# Optional Let's Encrypt / certificate overrides
# LETSENCRYPT_CHALLENGES_DIR=./dev/letsencrypt_challenges
# LETSENCRYPT_DIR=./dev/certs
# DEV_CERTS_DIR=/absolute/path/to/your/local/letsencrypt-style/certs
EOF
    log::info "Created ${LETSENCRYPT_ENV}"
else
    log::info "${LETSENCRYPT_ENV} already exists, skipping."
fi

DEV_ENV="${ENV_DIR}/dev.env"
if [[ ! -f "${DEV_ENV}" ]]; then
    cat > "${DEV_ENV}" <<EOF
# Dev container environment variables
# Add any development-specific overrides here
EOF
    log::info "Created ${DEV_ENV}"
else
    log::info "${DEV_ENV} already exists, skipping."
fi

log::ok "Environment files initialised in ${ENV_DIR}"
