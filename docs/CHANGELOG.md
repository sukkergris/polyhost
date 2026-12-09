# Changelog

## 2026-12-09 — Dev certificates via mkcert

### Problem

`https://p-admin.local` loaded but the browser showed **"Not secure"**, even
after `bootstrap-development.sh` had "registered" the certificate.

Diagnosis:

- nginx served the right certificate (fingerprint matched
  `development/letsencrypt/live/p-admin.local/fullchain.pem`) with correct SANs.
- `trust anchor --store` had added it on the host, but p11-kit filed it as
  `certificate-category: other-entry` rather than `authority`, because it was a
  self-signed **leaf** cert (no `basicConstraints CA:TRUE`).
- Entries in that category are left out of the TLS CA bundle
  (`/etc/ssl/certs/ca-certificates.crt`), so `curl https://p-admin.local`
  failed with exit 60. Browsers likewise only trust server certs that chain to
  a CA.
- Adding `CA:TRUE` to the same cert doesn't help: Firefox then rejects it with
  `MOZILLA_PKIX_ERROR_CA_CERT_USED_AS_END_ENTITY`.

Bottom line: a self-signed leaf cert can't be made trusted by any browser. You
need a local CA that signs the leaf certs.

### Change

- `bootstrap-development.sh` uses [mkcert](https://github.com/FiloSottile/mkcert):
  `mkcert -install` creates a local CA and installs it in the system trust store
  and browser NSS databases (Firefox/Chrome), then issues the dev certs signed by
  it. The output stays Let's-Encrypt-shaped (`fullchain.pem`, `cert.pem`,
  `privkey.pem` under `development/letsencrypt/live/<domain>/`), so nginx
  config is unchanged.
- `lib-bash/certs/certs.sh`: `create_selfsigned_cert`,
  `create_selfsigned_cert_letsencrypt_like` and `trust_dev_cert` are replaced
  by `issue_dev_cert CERT_DIR DOMAIN...`. `create_dummy_cert` (nginx's
  catch-all server) is unchanged.
- Removed `lib-bash/certs/trust-dev-cert.{linux,macos,windows}.sh`, since mkcert
  handles the trust store on every platform.
- No more generated `req.cnf` / `<domain>.crt` / `<domain>.key` in the cert
  directories.

### Migration (once per machine)

```sh
sudo pacman -S mkcert            # or brew / choco install mkcert
# remove the old self-signed anchors
sudo trust anchor --remove /etc/ca-certificates/trust-source/p-admin.local.p11-kit
sudo trust anchor --remove /etc/ca-certificates/trust-source/p-marketing.local.p11-kit
rm -rf development/letsencrypt/live/*   # drop the old req.cnf/*.crt/*.key
task startup:bootstrap           # on the host, not in the devcontainer
docker restart polyhost-debian-nginx-1
```

Then restart the browser.

### Note

- mkcert's CA key lives in `$(mkcert -CAROOT)` on the host. Don't share it:
  anyone who has it can issue certs your machine trusts.
- On WSL, `mkcert -install` only trusts the CA inside Linux. Windows browsers
  need it run on the Windows side as well.
