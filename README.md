<p align="center">
  <img src="docs/brand/logo.svg" width="96" height="96" alt="Contest Keeper logo">
</p>

<h1 align="center">ck-infra</h1>

<p align="center">How the Contest Keeper apps are deployed and run: Terraform, deploy workflows and server setups.<br>
The app repositories only hold code.</p>

Today it deploys Keeper Hub ([`ck-hub`](https://github.com/contest-keeper/ck-hub)) and the develop
website ([`ck-website`](https://github.com/contest-keeper/ck-website), [`infra/website`](infra/website)),
and it publishes the develop Forge installer for the site's download button.

```mermaid
flowchart LR
  hubrepo["ck-hub merge or release"] -->|image ghcr.io/contest-keeper/ck-hub| compose["Docker Compose: Caddy, Hub, PostgreSQL"]
  hubrepo -->|deploy-azure.yml| azure["Azure: Container Apps, Key Vault, mail, storage"]
  siterepo["ck-website merge to develop"] -->|deploy-website.yml| site["develop website"]
```

## Deploy the Hub

| Way | Folder | For |
|---|---|---|
| Docker Compose (Hub + PostgreSQL + automatic HTTPS) | [`compose/`](compose) | One machine you manage: a VM, a spare PC, a VPS |
| Microsoft Azure, by Terraform | [`infra/azure/`](infra/azure), guide in [`docs/azure.md`](docs/azure.md) | A managed setup with HTTPS, mail and backups |

Both run the image `ghcr.io/contest-keeper/ck-hub`, which every Hub release publishes with an SBOM and a
signed build provenance attestation. Pin a version (`:0.1.0`) instead of `latest`.

### Docker Compose

```sh
cd compose
cp .env.example .env          # set POSTGRES_PASSWORD (long, random) and CK_DOMAIN
docker compose up -d
```

Point `CK_DOMAIN` at the machine and open ports 80 and 443: Caddy gets and renews the certificate. Then
make the first organizer account (the password is typed at a prompt, never passed as an argument):

```sh
docker compose run --rm -it hub create-user admin
```

Update with `docker compose pull && docker compose up -d`. The data is in the `db-data` volume; back it
up with `docker compose exec db pg_dump -U ckhub ckhub > backup.sql`.

### Azure

Run `infra/azure/bootstrap.sh` once, set the GitHub variables and environments it prints, then let
`ck-hub` deploy: every merge to `develop` goes to the develop environment, every release to production.
On Azure the Hub can answer on its own domain with a managed certificate (DNS records are made in
Cloudflare by the deploy) and sends mail through Azure Communication Services Email
([`infra/azure/mail.tf`](infra/azure/mail.tf)). Details: [`docs/azure.md`](docs/azure.md).

## Test

Every pull request checks the Terraform (`fmt`, `validate`), the compose file, the workflows and the
shell scripts. To check locally:

```sh
terraform fmt -check -recursive infra
(cd infra/azure && terraform init -backend=false && terraform validate)
(cd infra/website && terraform init -backend=false && terraform validate)
(cd compose && POSTGRES_PASSWORD=x docker compose config -q)
```

## Links

[Contribution guide](https://github.com/contest-keeper/.github/blob/main/CONTRIBUTING.md) ·
[Conventions](https://github.com/contest-keeper/.github/tree/main/conventions) ·
[Security policy](https://github.com/contest-keeper/.github/blob/main/SECURITY.md) ·
[Apache License 2.0](LICENSE)
