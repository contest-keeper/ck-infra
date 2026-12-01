<p align="center">
  <img src="docs/brand/logo.svg" width="96" height="96" alt="Contest Keeper logo">
</p>

<h1 align="center">ck-infra</h1>

<p align="center">How the Contest Keeper apps are deployed and run: Terraform, deploy workflows and server setups.<br>
The app repositories only hold code.</p>

<p align="center">
  <img alt="Terraform" src="https://img.shields.io/badge/Terraform-844fba?style=flat-square&logo=terraform&logoColor=white">
  <img alt="Azure and Docker Compose" src="https://img.shields.io/badge/Azure%20%C2%B7%20Docker%20Compose-2f7bf5?style=flat-square">
  <img alt="License: Apache-2.0" src="https://img.shields.io/badge/license-Apache--2.0-3a3a3a?style=flat-square">
  <img alt="Status: work in progress" src="https://img.shields.io/badge/status-work%20in%20progress-d69e2e?style=flat-square">
  <img alt="Reviewed by CodeRabbit" src="https://img.shields.io/coderabbit/prs/github/contest-keeper/ck-infra?style=flat-square&label=Reviewed%20by%20CodeRabbit&logo=coderabbit">
</p>

<p align="center">
  <a href="#deploy-the-hub">Deploy the Hub</a> ·
  <a href="docs/azure.md">Azure guide</a> ·
  <a href="https://github.com/contest-keeper/ck-hub">Keeper Hub</a> ·
  <a href="https://github.com/contest-keeper">Contest Keeper</a>
</p>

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
