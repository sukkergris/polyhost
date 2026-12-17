#!/usr/bin/env bash
# Verifies the mkcert dev certs made by scripts/bootstrap-development.sh.
# Runs on the host and in the devcontainer. Per cert dir it checks:
#   1. fullchain.pem and privkey.pem exist
#   2. the cert has not expired and its SANs cover every dev domain
#   3. it was signed by mkcert's root CA (development/mkcert/rootCA.pem)
#   4. nginx actually serves that same cert (catches a missing reload)
# Exits non-zero if any check fails. See docs/devcontainer-networking.md.

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"

# shellcheck source=/dev/null
source "$SCRIPT_DIR/../lib-bash/header.sh"
load_module "helpers"

load_env_file "$PROJECT_ROOT/.devcontainer/debian/.env"
: "${ADMIN_DOMAIN:?ADMIN_DOMAIN missing in .devcontainer/debian/.env}"
: "${MARKETING_DOMAIN:?MARKETING_DOMAIN missing in .devcontainer/debian/.env}"

CA_FILE="$PROJECT_ROOT/development/mkcert/rootCA.pem"
failures=0

fail() {
  log::error "$*"
  failures=$((failures + 1))
}

fingerprint() {
  openssl x509 -noout -fingerprint -sha256 | cut -d= -f2
}

# verify_cert DOMAIN... — same grouping as create_dev_cert in bootstrap:
# the cert dir is named after the first domain, the rest are extra SANs.
verify_cert() {
  local primary="$1"
  local dir="$PROJECT_ROOT/development/letsencrypt/live/$primary"
  local cert="$dir/fullchain.pem"
  local d served served_pem

  log::info "── $primary"

  # 1. Files
  if [[ ! -f "$cert" || ! -f "$dir/privkey.pem" ]]; then
    fail "Missing fullchain.pem/privkey.pem in $dir (run 'task startup:bootstrap' on the host)"
    return
  fi

  # 2. Expiry and names
  if openssl x509 -in "$cert" -noout -checkend 0 >/dev/null; then
    log::ok "Valid until $(openssl x509 -in "$cert" -noout -enddate | cut -d= -f2)"
  else
    fail "Expired: $cert"
  fi

  for d in "$@"; do
    if openssl x509 -in "$cert" -noout -checkhost "$d" | grep -q 'does match'; then
      log::ok "SAN covers $d"
    else
      fail "SAN does not cover $d (re-run bootstrap after changing domains)"
    fi
  done

  # 3. Signed by mkcert's CA
  if [[ ! -f "$CA_FILE" ]]; then
    log::warn "Skipping CA check: $CA_FILE not found (run 'task startup:bootstrap' on the host)"
  elif openssl verify -CAfile "$CA_FILE" "$cert" >/dev/null 2>&1; then
    log::ok "Signed by $(openssl x509 -in "$CA_FILE" -noout -subject -nameopt multiline | awk -F' = ' '/commonName/ {print $2}')"
  else
    fail "Not signed by the CA in $CA_FILE"
  fi

  # 4. nginx serves the cert on disk
  served_pem="$(timeout 5 openssl s_client -connect "$primary:443" -servername "$primary" </dev/null 2>/dev/null | openssl x509 2>/dev/null || true)"
  served="$(fingerprint <<<"$served_pem" 2>/dev/null || true)"
  if [[ -z "$served" ]]; then
    log::warn "Could not reach https://$primary (is nginx running?)"
  elif [[ "$served" == "$(fingerprint <"$cert")" ]]; then
    log::ok "nginx serves this cert"
  elif openssl x509 -noout -subject <<<"$served_pem" | grep -q 'CN *= *_$'; then
    fail "nginx serves the catch-all dummy cert: no server block for $primary in nginx/conf.d/"
  else
    fail "nginx serves an older cert. Reload it: docker exec polyhost-debian-nginx-1 nginx -s reload"
  fi
}

# Keep in sync with the create_dev_cert calls in scripts/bootstrap-development.sh.
verify_cert "$ADMIN_DOMAIN" "www.$ADMIN_DOMAIN" "squidex.$ADMIN_DOMAIN" "www.squidex.$ADMIN_DOMAIN"
verify_cert "$MARKETING_DOMAIN" "www.$MARKETING_DOMAIN"

if ((failures > 0)); then
  log::error "$failures check(s) failed"
  exit 1
fi
log::ok "All dev cert checks passed"
