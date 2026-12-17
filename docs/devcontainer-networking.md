# curl med dev-domæner inde fra din devcontainer

Sådan kalder du fx `https://p-admin.local` og `https://squidex.p-admin.local`
med curl inde fra din devcontainer, med rigtige domænenavne og gyldig TLS.

## Sådan hænger det sammen

Din devcontainer (`dev`) og `nginx` er to forskellige containere i det samme
compose project (`.devcontainer/debian/d-c.yml`). De er begge med på netværket
`internal`, og nginx har dev-domænerne som network aliases:

```yaml
nginx:
  networks:
    internal:
      aliases:
        - ${ADMIN_DOMAIN}            # p-admin.local
        - squidex.${ADMIN_DOMAIN}    # squidex.p-admin.local
        ...
```

Når du kører `curl https://p-admin.local` inde fra din devcontainer, sker der
det her:

1. Dockers DNS slår navnet op og svarer med nginx-containerens IP. Hverken
   hostens `/etc/hosts` eller `localhost` er involveret.
2. curl forbinder direkte til nginx på port 443 over `internal`. Port-mappingen
   `443:443` bruges kun af din host (browseren). Den har ikke noget med det her
   at gøre.
3. nginx vælger `server_name` ud fra SNI/Host og sender svaret tilbage.

Navneopslaget kan du tjekke sådan:

```console
$ getent hosts p-admin.local squidex.p-admin.local
172.26.0.4  p-admin.local
172.26.0.4  squidex.p-admin.local      ← nginx-containeren

$ curl https://p-admin.local/
curl: (60) SSL certificate problem: unable to get local issuer certificate

$ curl -k https://p-admin.local/
200
```

Navnene virker altså, og nginx svarer med 200. Det eneste, der fejler, er at
curl ikke stoler på certifikatet.

## Det der mangler: mkcerts root CA

Certifikatet er lavet af mkcert på din host. Din host stoler på mkcerts root
CA, men din devcontainer kender den ikke. Det klares i to trin:

```bash
# 1. på hosten: laver certifikater og eksporterer rootCA.pem
#    til development/mkcert/ (gitignored)
task startup:bootstrap

# 2. i din devcontainer: lægger rootCA.pem i system trust store
task startup:trust-ca
```

Trin 2 kører også automatisk fra `.devcontainer/scripts/post-create.sh`, så
efter en rebuild skal du ikke gøre noget, så længe `development/mkcert/rootCA.pem`
findes. Scriptet (`.devcontainer/scripts/trust-dev-ca.sh`) kan køres igen når
som helst; det gør ingenting, hvis CA'en allerede er installeret.

Kun `rootCA.pem` bliver kopieret. **`rootCA-key.pem` må aldrig forlade
hosten**, for med den kan man udstede certifikater, som din browser stoler på.

Tjek det hele med `task startup:verify-certs`. Det virker både på hosten og i
din devcontainer og tjekker for hvert domæne: om filerne findes, udløbsdato,
SAN, om certifikatet er udstedt af mkcert-CA'en, og om nginx faktisk sender det
certifikat, der ligger på disken. Efter en ny bootstrap skal nginx reloades:
`docker exec polyhost-debian-nginx-1 nginx -s reload`.

Bemærk: curl, wget, Python m.fl. bruger system trust store. Node.js gør ikke.
Der skal du sætte
`NODE_EXTRA_CA_CERTS=/usr/local/share/ca-certificates/mkcert-dev.crt`.

## Dine egne domæner, fx `just-4-fun.test`

Sæt `ADMIN_DOMAIN=just-4-fun.test` i `.devcontainer/debian/.env`. Så får nginx
automatisk aliasserne `just-4-fun.test`, `squidex.just-4-fun.test` osv. Bagefter
skal du:

- køre `task startup:bootstrap` igen på hosten, så der kommer nye certifikater
  og nginx config til det nye domæne
- genskabe nginx-containeren (`docker compose ... up -d nginx`). Aliasser bliver
  kun sat, når en container oprettes, så en genstart er ikke nok.

Herefter virker `curl https://just-4-fun.test` og
`curl https://squidex.just-4-fun.test` både fra din devcontainer og fra din host,
uden `-k`.
