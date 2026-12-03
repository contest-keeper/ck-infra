<p align="center">
  <img src="docs/brand/logo.svg" width="96" height="96" alt="Contest Keeper logo">
</p>

<h1 align="center">ck-infra</h1>

<p align="center">How the Contest Keeper apps are deployed and run: Terraform and deploy workflows.<br>
The app repositories only hold code.</p>

<p align="center">
  <img alt="Terraform" src="https://img.shields.io/badge/Terraform-844fba?style=flat-square&logo=terraform&logoColor=white">
  <img alt="Azure" src="https://img.shields.io/badge/Azure-2f7bf5?style=flat-square&logo=microsoftazure&logoColor=white">
  <img alt="License: Apache-2.0" src="https://img.shields.io/badge/license-Apache--2.0-3a3a3a?style=flat-square">
  <img alt="Status: work in progress" src="https://img.shields.io/badge/status-work%20in%20progress-d69e2e?style=flat-square">
  <img alt="Reviewed by CodeRabbit" src="https://img.shields.io/coderabbit/prs/github/contest-keeper/ck-infra?style=flat-square&label=Reviewed%20by%20CodeRabbit&logo=coderabbit">
<a href="https://sonarcloud.io/project/overview?id=contest-keeper_ck-infra"><img alt="Quality gate" src="https://img.shields.io/sonar/quality_gate/contest-keeper_ck-infra?server=https%3A%2F%2Fsonarcloud.io&style=flat-square&logo=sonarcloud"></a>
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
  hubrepo["ck-hub merge to develop"] -->|deploy.yml, image ghcr.io/contest-keeper/ck-hub| azure["Azure: Container Apps, Cosmos DB, Key Vault, mail, storage"]
  manual["run by hand"] -->|deploy-azure.yml| azure
  siterepo["ck-website merge to develop"] -->|deploy-website.yml| site["develop website"]
  forgerepo["ck-forge merge to develop"] -->|publish-download.yml| download["develop Forge installer, private storage"]
```

## Deploy the Hub

The Hub runs on Microsoft Azure, made by Terraform ([`infra/azure/`](infra/azure), guide in
[`docs/azure.md`](docs/azure.md)): Container Apps, Cosmos DB, HTTPS and mail. It runs the image `ghcr.io/contest-keeper/ck-hub`, which every Hub release
publishes with an SBOM and a signed build provenance attestation. Pin a version (`:0.1.0`) instead of `latest`.

### Azure

Run `infra/azure/bootstrap.sh` once, set the GitHub variables and environments it prints, then let
`ck-hub` deploy: every merge to `develop` goes to the develop environment. Production is deployed by hand
with the **Deploy to Azure** workflow ([`deploy-azure.yml`](.github/workflows/deploy-azure.yml)).
On Azure the Hub can answer on its own domain with a managed certificate (DNS records are made in
Cloudflare by the deploy) and sends mail through Azure Communication Services Email
([`infra/azure/mail.tf`](infra/azure/mail.tf)). Details: [`docs/azure.md`](docs/azure.md).

With the GitHub environment variable `OUTAGE_QUEUE=true`, the deploy also makes a Service Bus queue and a proxy
in front of the Hub ([`queue.tf`](infra/azure/queue.tf), [`ingress.tf`](infra/azure/ingress.tf)): it keeps what
sticks send while the Hub cannot take it and serves `/status`. Run `bootstrap.sh` again before turning it on;
it cannot simply be turned off again. The `develop` settings put the domain on this proxy, so they need it on.
Cosmos DB is backed up daily and the copies are kept for a week. With `monthly_budget` above 0, Azure mails a
cost warning ([`budget.tf`](infra/azure/budget.tf)).

## Test

Every pull request checks the Terraform (`fmt`, `validate`), the workflows and the
shell scripts. To check locally:

```sh
terraform fmt -check -recursive infra
(cd infra/azure && terraform init -backend=false && terraform validate)
(cd infra/website && terraform init -backend=false && terraform validate)
```

## Links

[Contribution guide](https://github.com/contest-keeper/.github/blob/main/CONTRIBUTING.md) ·
[Conventions](https://github.com/contest-keeper/.github/tree/main/conventions) ·
[Security policy](https://github.com/contest-keeper/.github/blob/main/SECURITY.md) ·
[Apache License 2.0](LICENSE)
