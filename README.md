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
  <a href="#how-it-fits">How it fits</a> ·
  <a href="#deploy-the-hub">Deploy the Hub</a> ·
  <a href="docs/azure.md">Azure guide</a> ·
  <a href="https://github.com/contest-keeper/ck-hub">Keeper Hub</a> ·
  <a href="https://github.com/contest-keeper">Contest Keeper</a>
</p>

Today it deploys Keeper Hub ([`ck-hub`](https://github.com/contest-keeper/ck-hub)) and the develop
website ([`ck-website`](https://github.com/contest-keeper/ck-website), [`infra/website`](infra/website)),
and it publishes the develop Forge installer for the site's download button.

It is for whoever runs these services. It is a work in progress.

## How it fits

<p align="center"><img src="docs/images/how-it-fits.svg" width="100%" alt="Keeper Forge writes the USB sticks and registers them with Keeper Hub. Each stick sends signed reports to the Hub and gets commands back. Contestants submit to the judge, and the Hub reads the judge's submission list to compare."></p>

[Keeper Forge](https://github.com/contest-keeper/ck-forge) prepares the sticks,
[Keeper OS](https://github.com/contest-keeper/ck-os) runs on them,
[Keeper Hub](https://github.com/contest-keeper/ck-hub) collects what they report and compares it with
the judge. They share the code in [ck-protocol](https://github.com/contest-keeper/ck-protocol); the Hub is
deployed with [ck-infra](https://github.com/contest-keeper/ck-infra).

## What deploys what

<p align="center"><img src="docs/images/infra-deploys.svg" width="100%" alt="A merge to develop updates the develop Hub, website or downloads. Promoting to main, or a release, updates production after approval. Keeper OS images reach a Hub from a release or a manual run."></p>

## Deploy the Hub

The Hub runs on Microsoft Azure, made by Terraform ([`infra/azure/`](infra/azure), guide in
[`docs/azure.md`](docs/azure.md)): Container Apps, Cosmos DB, HTTPS and mail. It runs the image `ghcr.io/contest-keeper/ck-hub`, which every Hub release
publishes with an SBOM and a signed build provenance attestation. Pin a version (`:0.1.0`) instead of `latest`.

### Azure

Run `infra/azure/bootstrap.sh` once, set the GitHub variables and environments it prints, then let
`ck-hub` deploy: every merge to `develop` goes to the develop environment. Production is deployed when `develop` is promoted to `main`, once a reviewer approves the `production` environment, or by hand
with the **Deploy to Azure** workflow ([`deploy-azure.yml`](.github/workflows/deploy-azure.yml)); it runs release versions only.
On Azure the Hub can answer on its own domain with a managed certificate (DNS records are made in
Cloudflare by the deploy) and sends mail through Azure Communication Services Email
([`infra/azure/mail.tf`](infra/azure/mail.tf)). Details: [`docs/azure.md`](docs/azure.md).

With the GitHub environment variable `OUTAGE_QUEUE=true`, the deploy also makes a Service Bus queue and a proxy
in front of the Hub ([`queue.tf`](infra/azure/queue.tf), [`ingress.tf`](infra/azure/ingress.tf)): it keeps what
sticks send while the Hub cannot take it and serves `/status`. Run `bootstrap.sh` again before turning it on;
it cannot simply be turned off again. The `develop` settings put the domain on this proxy, so they need it on.
Cosmos DB is backed up daily and the copies are kept for a week. With `monthly_budget` above 0, Azure mails a
cost warning ([`budget.tf`](infra/azure/budget.tf)).

### First use

After the first deploy, make the first organizer account
([docs/azure.md](docs/azure.md#first-organizer-account)), then register sticks from Keeper Forge.

## Security

- GitHub Actions signs in to Azure with OIDC: there is no client secret. Each environment has its own
  identity, and the GitHub environment rules decide who can deploy.
- Cosmos DB has key sign-in switched off; the Hub uses its managed identity.
- The Hub's secrets are in the Key Vault and never in the Terraform state. The state is still private: it holds
  the mail access key (Azure reports it on the Communication Service) and the image pull token.
- Optional Codeforces API credentials, for private gym and group rounds: put the key and secret in the GitHub
  secrets `CK_CODEFORCES_KEY` and `CK_CODEFORCES_SECRET` of the Hub repository (set both or neither), and in ck-infra
  as well: a manual **Deploy to Azure** run reads this repository's secrets and would otherwise remove them.
  Create them in Codeforces (Settings, API) on the account that is a member of those groups or gyms.

## Troubleshooting

| Deploy stops with | See |
|---|---|
| `ExpressCustomDomainsNotSupported` | Custom domains need a regular Container Apps environment: [docs/azure.md](docs/azure.md#a-name-of-your-own-for-the-hub). |
| `AuthorizationFailed` in a shared environment | The deploy identity needs a role on it: [docs/azure.md](docs/azure.md#running-in-an-environment-that-already-exists). |

## Known limits

- The ways to make the first account on Azure are not verified.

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
