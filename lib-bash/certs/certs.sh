#!/usr/bin/env bash

# Bash version of pragma once
[[ -n "${_CERTS_LOADED:-}" ]] && return 0
_CERTS_LOADED=1

# ------------------------------------------------------------------
# create_dummy_cert [OUT_DIR]
#
# Creates a minimal self-signed cert — no SAN, no passphrase, 10-year validity.
# Used as a placeholder so nginx can start before a real cert exists.
# LESSON: "${1:-$PROJECT_ROOT/nginx/ssl}" is a default-value substitution.
# If $1 is unset or empty, use the fallback on the right of :-.
# ------------------------------------------------------------------
create_dummy_cert() {
  local out_dir="${1:-$PROJECT_ROOT/nginx/ssl}"

  mkdir -p "$out_dir"
  # MSYS2_ARG_CONV_EXCL excludes just the "/CN=..." value from Git Bash's path
  # conversion (which would otherwise mangle it into a Windows path before it
  # reaches openssl.exe), while leaving -out/-keyout path conversion intact.
  MSYS2_ARG_CONV_EXCL="/CN=" openssl req -x509 -nodes \
    -newkey rsa:2048 \
    -days 3650 \
    -out "$out_dir/dummy.crt" \
    -keyout "$out_dir/dummy.key" \
    -subj "/CN=_"
}

# ------------------------------------------------------------------
# issue_dev_cert CERT_DIR DOMAIN...
#
# Issues a dev cert for all DOMAINs (first one is the CN) with mkcert and
# writes it Let's-Encrypt-shaped (fullchain.pem, cert.pem, privkey.pem) into
# CERT_DIR. `mkcert -install` puts mkcert's local CA in the system trust store
# and browser NSS databases (idempotent). A local CA is required: browsers
# don't accept a self-signed leaf cert as trusted, even if it's in the store.
# ------------------------------------------------------------------
issue_dev_cert() {
  local cert_dir="${1:?cert_dir is required}"
  shift

  # Trust-store installation is host-level and should not run from containers.
  if (declare -F is_container_runtime >/dev/null && is_container_runtime) || [[ -f "/.dockerenv" ]] || [[ -f "/run/.containerenv" ]]; then
    printf 'Refusing to issue dev cert inside container runtime. Run this step on host instead.\n' >&2
    return 1
  fi

  if ! command -v mkcert >/dev/null 2>&1; then
    printf 'mkcert not found. Install it (Arch: pacman -S mkcert, macOS: brew install mkcert, Windows: choco install mkcert).\n' >&2
    return 1
  fi

  mkdir -p "$cert_dir"
  mkcert -install || return 1
  mkcert -cert-file "$cert_dir/fullchain.pem" -key-file "$cert_dir/privkey.pem" "$@" || return 1
  # mkcert has no intermediate, so the chain is just the leaf.
  cp "$cert_dir/fullchain.pem" "$cert_dir/cert.pem"
}

# ------------------------------------------------------------------
# export_dev_ca OUT_DIR
#
# Copies mkcert's public root CA (rootCA.pem) to OUT_DIR so the devcontainer
# can trust it too (.devcontainer/scripts/trust-dev-ca.sh). Never copies
# rootCA-key.pem: with that key anyone can mint certs your browser trusts.
# ------------------------------------------------------------------
export_dev_ca() {
  local out_dir="${1:?out_dir is required}"
  local ca_root

  ca_root="$(mkcert -CAROOT)" || return 1
  mkdir -p "$out_dir"
  cp "$ca_root/rootCA.pem" "$out_dir/rootCA.pem"
}
