# Keeper Hub on Azure

**In short:** Terraform in `infra/azure` builds everything the Hub needs on Azure: the container, the database,
the secrets vault, storage and mail. Run `bootstrap.sh` once per environment; after that, merges in ck-hub
deploy by themselves. This guide covers the one-time setup, names, domains, mail and what to do when a deploy
stops.

Two environments, each in its own Azure subscription, with its own state, database and Azure identity. The resource group has the same name (`rg-ckhub`) in both, because the subscription is the environment:

| Environment | Resource group | Runs | Deployed |
|---|---|---|---|
| `develop` | `rg-ckhub` | the newest `develop` build (`:sha-<commit>`), sleeps when idle | automatically after every merge to `develop` |
| `production` | `rg-ckhub` | a released version (`:0.2.0`), always on | automatically when `develop` is promoted to `main`, once you approve it |

What each one contains:

| Resource | Why |
|---|---|
| Container App + environment | Runs the Hub image. Azure gives it an `https://....azurecontainerapps.io` address with its own certificate. One copy at most: the Hub counts login lockouts in memory. |
| Azure Cosmos DB account (free tier: 1000 RU/s and 25 GB, one per subscription) | The Hub's data, in the `ckhub` database and `hub` container ([`cosmos.tf`](../infra/azure/cosmos.tf)). Develop and production scale automatically up to 4000 RU/s (`cosmos_autoscale_max_throughput`); an environment without that value keeps a manual 1000 RU/s. Account keys are off: only the Hub's identity signs in, with the role Cosmos DB Built-in Data Contributor. |
| Key Vault | Holds the Forge update signing key (ck-forge writes it with the deploy identity) and the secrets of the Hub and the proxy: the settings signing key, the proxy's secret and the mail key ([`secrets.tf`](../infra/azure/secrets.tf)). Terraform writes those with write-only values, so its state never holds them. The Hub has no role on the vault: it may read only its own three secrets, use the key `org-data-kek` (wrap and unwrap only; it wraps the organisations' data keys and the stick secrets), and the proxy may read only its own one secret. The deploy identity holds Key Vault Crypto Officer on the vault to make that key, so `bootstrap.sh` must be run again before the deploy that adds it. The Container App reaches the storage account through its own managed identity (`id-...`), which has only: Storage Blob Delegator on the storage account, Storage Blob Data Reader on the `downloads` container and Storage Blob Data Contributor on the `recordings` container. |
| Log Analytics workspace | The Hub's logs (30 days, the shortest Azure keeps), sent by a diagnostic setting on the Container Apps environment. In production (`audit_logs`) also who wrote or deleted data: Cosmos DB control-plane requests, blob writes and deletes, Service Bus operations and mail sent; never reads. |

Rough cost: Cosmos DB is free within 1000 RU/s and 25 GB (only one account per subscription gets the free tier).
Autoscale bills each hour above 1000 RU/s at 1.5 times the manual price: nothing when idle, about 260 USD for a whole
month at 4000 RU/s (list price, the same in Germany West Central and East US).
A Container App kept on costs 5 to 10 EUR, almost nothing for one that sleeps. Check the Azure pricing page for today's numbers.

## How a change reaches Azure

1. A pull request is merged into `develop` in `ck-hub`: the workflow `develop.yml` builds the image, publishes
   `ghcr.io/contest-keeper/ck-hub:sha-<commit>` and `:develop`, and deploys it to the `develop` environment.
2. `release-please` keeps a release pull request open on `develop` that raises the version from the commit
   messages (`feat` raises the minor, `fix` the patch, `feat!` the major) and writes the changelog. Merging it
   tags the release.
3. `develop` is promoted to `main`. The workflow `production.yml` tags the image of the release commit as
   `:<version>`, `:<major>.<minor>` and `:latest` (it is not built again) and starts the production deploy, which
   waits for your approval in the `production` environment.

The version is never typed by hand. Rolling back is running **Deploy to Azure** with an older version.

**When a change needs the bootstrap.** The deploy identity may hand out only the roles listed in `infra/azure/bootstrap.sh`, and a change to that script takes effect only when a person with Azure rights runs it again for each environment. A Terraform role assignment for a role that is not in the list fails the apply with a 403. Two checks guard this on every pull request: `check-bootstrap-roles.sh` fails when Terraform assigns a role that `bootstrap.sh` does not list, and a pull request that changes `bootstrap.sh` gets the label `needs-bootstrap`. Run `bootstrap.sh` for develop and production, then merge it, never the other way round. To drop a role, do it in two pull requests: first remove the Terraform assignment and let it deploy, then remove the role from `bootstrap.sh`; the other order leaves the deploy identity unable to delete the assignment.

**When a change switches the Cosmos database between manual and autoscale.** The azurerm provider does not make that switch ("not supported via Terraform"); an apply that tries fails without deleting anything. Before the first deploy that carries the change, someone with Azure rights runs, for that environment, `az cosmosdb sql database throughput migrate --subscription <subscription> -g rg-ckhub -a <cosmos account> -n ckhub -t autoscale` (or `-t manual` to go back). The apply then only sets the maximum (`cosmos_autoscale_max_throughput`). For develop run it before the next ck-hub Develop deploy after the merge; for production before approving the production deploy.

## One-time setup

You need the Azure CLI, the GitHub CLI, a subscription where you may create resources and role assignments, and
admin rights on the GitHub organization.

1. **Make the environments first**: `develop` and `production` in `ck-hub`, `ck-infra`, `ck-forge` and
   `ck-website` (Settings, Environments). On `production`, add yourself as a required reviewer and allow deployments
   from `main` only in `ck-hub`, `ck-infra` and `ck-website` (ck-hub deploys production when `develop` is promoted to
   `main`), and from `develop` only in `ck-forge` (its releases are tagged and built from `develop`). On `develop`, allow the `develop` branch only. These rules are what
   decide who can deploy: Azure trusts the environment name. Do this before the bootstrap: until the rules exist,
   any job naming the environment can sign in.

2. **Sign in and run the bootstrap** (it asks before it does anything):

   ```sh
   az login
   bash infra/azure/bootstrap.sh <develop|production> <location>   # optional third: GitHub owner
   ```

   It makes the resource groups, a locked-down storage account for the Terraform state, and one Entra application
   per environment that GitHub Actions signs in as through OIDC. There is **no client secret** to store or
   rotate: each application only trusts tokens GitHub issues for that environment of `ck-hub`, `ck-infra`,
   `ck-forge` or `ck-website`, and only has rights on its own resource group (plus the state container). A develop deploy cannot touch
   production.

   It also makes a second, narrower application per environment (`ck-publish-<env>`, for `ck-forge`: Reader on the
   group and Storage Blob Data Contributor on the `downloads` container of `stckhub<env>plc001` and the `$web`
   container of `stckweb<env>plc001` only, never recordings; it has no Contributor and cannot change roles; those
   accounts are made by the first deploy, so run the script again after it) that the publish workflow uses when
   `AZURE_PUBLISH_CLIENT_ID_<ENV>` is set, and puts a `CanNotDelete` lock on the state group. To change that group
   yourself, remove the lock first (`az lock delete --name keep-state --resource-group rg-ckhub-tfstate`); a run with
   `REMOVE_OLD_STATE_ROLE=1` takes it off and puts it back by itself. After a manual change, put it back with
   `az lock create --name keep-state --lock-type CanNotDelete --resource-group rg-ckhub-tfstate --notes "Terraform state of Keeper Hub (bootstrap.sh)"`:
   until then the state group, which holds the environment's secrets, can be deleted.

3. **Set the GitHub variables** the script prints (`gh variable set ...`, organization level). They are
   identifiers, not secrets. That includes `AZURE_PUBLISH_CLIENT_ID_<ENV>`; without it the publish workflow keeps using the deploy identity.

4. **Make the Hub image public.** On GitHub: the organization's Packages, `ck-hub`, Package settings, change
   visibility to public, so Azure can pull it without a stored token. (It is open source; nothing secret is in the
   image.)

5. **First deploy.** Merge something into `develop` in `ck-hub`, or run **Deploy to Azure** by hand in
   `ck-infra` (environment, image tag, *apply*; run once without *apply* to read the plan). The job summary
   shows the Hub's address.

## First organizer account

The Hub has no default account. The account name is an email address, and the password (at least 12 characters) is
asked for at a prompt, never taken as an argument. Account keys are off, so from your own PC give your Azure user the
data role on the Cosmos DB account, make the accounts with `ck-hub` (built from the `ck-hub` repository; it signs in
with your `az login`, so select the environment's subscription first), and remove the role again:

```sh
az login
az account set --subscription <subscription id>
# In Git Bash, MSYS_NO_PATHCONV=1 keeps the scope "/" from being turned into a Windows path.
MSYS_NO_PATHCONV=1 az cosmosdb sql role assignment create -g rg-ckhub -a <cosmos account> --role-definition-id 00000000-0000-0000-0000-000000000002   --principal-id "$(az ad signed-in-user show --query id -o tsv)" --scope "/"
db=(--cosmos-endpoint "https://<cosmos account>.documents.azure.com:443/" --cosmos-region "<region>")
ck-hub create-user you@example.org "${db[@]}"
ck-hub make-staff you@example.org "${db[@]}"                                  # the Platform panel on the page
ck-hub create-org <slug> --name "<Name>" --owner you@example.org "${db[@]}"    # an account in no organization has no access
az cosmosdb sql role assignment list -g rg-ckhub -a <cosmos account> -o table
az cosmosdb sql role assignment delete -g rg-ckhub -a <cosmos account> --role-assignment-id <its id> --yes
```

In production the `keep-data` lock on the Cosmos account (see Safety below) also blocks the last command: as Owner,
run `az lock delete --name keep-data --resource <cosmos account resource id>` first, check with `role assignment list`
that the assignment is gone, then put the lock back with `bash infra/azure/bootstrap.sh production <region>`.

Not verified against Azure yet. Running `/ck-hub create-user` inside the container with `az containerapp exec` is not
verified either: the password prompt needs a terminal.

Then, as an owner or admin of an organization, tell the Hub about your sticks from Keeper Forge (`ck-forge registry push --hub <address> --user you@example.org`).

## Resource names

Names follow Microsoft's Cloud Adoption Framework convention, `<type>-<workload>-<environment>-<instance>`, with the
abbreviations of its [resource-abbreviations table](https://learn.microsoft.com/azure/cloud-adoption-framework/ready/azure-best-practices/resource-abbreviations).
The workload is `ckhub`, the environment `dev` or `prod` (the `environment` variable) and the instance `001`. For `dev`:

| Resource | Name |
|---|---|
| Key Vault | `kv-ckhub-dev-001` |
| Cosmos DB account | `cosmos-ckhub-dev-001` |
| Service Bus namespace | `sbns-ckhub-dev-001` |
| Container Apps environment | `cae-ckhub-dev-001` |
| Container Apps (Hub, proxy) | `ca-ckhub-hub-dev-001`, `ca-ckhub-ingress-dev-001` |
| Managed identities | `id-ckhub-hub-dev-001`, `id-ckhub-ingress-dev-001`, `id-ckhub-publish-dev-001` |
| Log Analytics workspace | `log-ckhub-dev-001` |
| Communication Services | `acs-ckhub-dev-001` |
| Storage account (downloads) | `stckhubdev001` (no dashes: storage names cannot have them) |

The email service (`ecs-...`), the alerts and the budget have no entry in Microsoft's table and keep their prefix with
the same ending.

**Environments that already exist keep the names they were made with**, which end in a random suffix (`ca-ckhub-i2s17`).
Azure cannot rename a Cosmos account, Key Vault, storage account, Service Bus namespace or Container App: a new name
deletes the resource and makes another, and the data in it is lost. `develop.tfvars` and `production.tfvars` therefore set
`legacy_names = true`, and a test fails if that path stops giving today's names. Moving an environment is a decision of its
own: copy what must survive (the Cosmos data, the Key Vault secrets including the update key), take `legacy_names` out, and
change what names the old resources (the `CK_IMAGE_DOWNLOAD_ACCOUNT` variable, the DNS records the plan shows).
The plan will not go through while the `prevent_destroy` guards stand: they are on the Cosmos account (`cosmos.tf`), the Key
Vault and the downloads storage account (`main.tf`) and the Service Bus namespace (`queue.tf`, when `outage_queue` is on).
Take them out in a branch for the move only, and put them back in the next change, once the new resources exist and the
old ones are gone.

## A name of your own for the Hub

**Only in a regular environment.** An *express* Container Apps environment refuses custom domains: the deploy
stops with `ExpressCustomDomainsNotSupported`. A subscription may allow only one regular environment (the
student one does), so the Hub can join an existing one instead of making its own, see the next section.

By default the Hub answers on Azure's address (`https://ca-....azurecontainerapps.io`). `custom_domain` in
the environment's tfvars gives it a name of your own as well, with a free certificate that Azure makes and
renews. The Hub keeps answering on Azure's address too, and the
deploy's health check still uses that one.

**DNS is made by the deploy.** Azure wants two records before it adds the name: a CNAME from the hostname to
the Container App, and a TXT record `asuid.<hostname>` with the app's verification id. When
`cloudflare_zone_id` is set, Terraform makes both in Cloudflare (DNS only, not proxied: a proxied record
hides them from Azure), waits a minute, and then adds the name. Adding the name does not make its certificate,
so the deploy then runs `az containerapp hostname bind`, which makes Azure's free managed certificate and
attaches it; it waits until the certificate is issued, which can take up to 20 minutes the first time. Do not make them by hand as well: the
deploy would stop at a record that exists already. For a record that does, delete it in Cloudflare, or
import it into the Terraform state.

What the deploy needs, once per environment:

| Where | Name | What |
|---|---|---|
| The calling repository's GitHub variables (organization or repository) | `CLOUDFLARE_ZONE_ID` | The zone id of the domain (Cloudflare, domain Overview, API section). Not a secret. |
| The calling repository's GitHub environment `develop` or `production` | secret `CLOUDFLARE_API_TOKEN` | A token with **Zone → DNS → Edit** on that one zone, and nothing else. Production's also needs **Zone → Single Redirect → Edit** for `zone_domain`. |

"Calling repository" is `ck-hub` for the deploys it starts after every build, and `ck-infra` for the manual
`deploy-azure.yml` run. A secret in one of them is not visible to the other, so set it in both.

Without `CLOUDFLARE_ZONE_ID` Terraform makes no records, and you have to create them yourself before the
deploy. Read the values with `terraform output custom_domain_target` (the CNAME's target) and
`terraform output custom_domain_verification_id` (the TXT's value).

### Behind Cloudflare

The GitHub environment variable `HUB_BEHIND_CLOUDFLARE=true` (`hub_behind_cloudflare`, [`hub_cloudflare.tf`](../infra/azure/hub_cloudflare.tf))
proxies the Hub's name through Cloudflare (Free plan: DDoS protection, the free managed WAF, one rate-limit rule) and
lets only Cloudflare's IPv4 ranges (`cloudflare_ipv4_ranges`) reach the proxy app. The certificate is then a 15-year
Cloudflare Origin CA certificate, bound to the proxy app: Azure's managed one cannot renew behind a proxy. The deploy
checks the Hub on its public name, since the Azure address refuses the runner.

The certificate is made **once by hand** per environment and passed in as the environment secrets `HUB_ORIGIN_CERT_PEM`
and `HUB_ORIGIN_KEY_PEM`, so no Cloudflare token needs SSL and Certificates Edit (on the develop token that permission
could change the zone's SSL for production too). Without both secrets the variable changes nothing and the plan warns.

1. Cloudflare dashboard → contestkeeper.com → **SSL/TLS → Origin Server → Create Certificate**.
2. **Generate private key and CSR with Cloudflare**, key type **RSA (2048)**.
3. Hostnames: remove the defaults (`*.contestkeeper.com`, `contestkeeper.com`) and enter only the environment's Hub
   name (`hub-dev.contestkeeper.com` for develop, `hub.contestkeeper.com` for production).
4. Certificate validity **15 years** → **Create**. Key format **PEM**.
5. Save the Origin Certificate as `origin.pem` and the Private Key as `origin.key` (the key is shown only once).
6. Set them in the environment of both repositories that deploy (ck-hub and ck-infra), then delete the files:

   ```sh
   for r in ck-hub ck-infra; do
     gh secret set HUB_ORIGIN_CERT_PEM -R contest-keeper/$r -e develop < origin.pem
     gh secret set HUB_ORIGIN_KEY_PEM -R contest-keeper/$r -e develop < origin.key
   done
   rm origin.pem origin.key
   ```

   Production: the same with `hub.contestkeeper.com` and `-e production`.

Callers of `deploy.yml` pass them as `hub_origin_cert_pem: ${{ secrets.HUB_ORIGIN_CERT_PEM }}` and
`hub_origin_key_pem: ${{ secrets.HUB_ORIGIN_KEY_PEM }}` (ck-hub `develop.yml` and `production.yml` too).
A new certificate in the secrets (a renewal or a new name) re-binds on the next deploy.

- **Needs** the ck-hub version that reads `CF-Connecting-IP` from Cloudflare's addresses and keeps every wait under
  Cloudflare's 100 s.
- **A name one label under the zone** (`hub-dev.contestkeeper.com`, not `hub.dev.contestkeeper.com`): the free
  Universal SSL certificate covers `*.contestkeeper.com` only.
- **A new name is deployed once with the variable off**, so Azure can check the DNS-only CNAME and add it. Then set the
  variable and deploy again.
- **Turning it off** is a deploy with the variable false: the record goes back to DNS only and Azure's managed
  certificate is bound again. Do not grey the cloud in the dashboard instead: only Cloudflare trusts the Origin CA certificate.
- **Zone rules** (`zone.tf`, made by production, which sets `zone_domain` and `cloudflare_hub_hosts`): Full (strict)
  TLS and no Browser Integrity Check on the Hub names, a skip of the managed WAF and the rate limit for the stick paths,
  a rate limit of 10 requests in 10 s per address on login and sign-up, and Bot Fight Mode off for the zone (it
  challenges sticks and cannot be skipped on the Free plan). Until production has applied them, a proxied develop Hub
  runs on the zone's defaults: check that SSL/TLS is Full or Full (strict) and Bot Fight Mode is off first.
- **Token**: nothing more for the Hub itself. Production's token needs **Config Rules**, **Zone WAF** and
  **Bot Management** Edit for the zone rules.

## Running in an environment that already exists

`shared_environment_name` and `shared_environment_resource_group` in the tfvars make the Hub join an existing
Container Apps environment instead of making one (develop once joined `kc-dash-env`; no environment file in this repository sets it today, so the Hub makes its own). Terraform only reads that
environment; it never changes or deletes it. The Hub's own environment and log workspace are not made, and
its logs go to the shared environment's workspace.

**The deploy identity needs a permission first, or the apply fails after it has removed the old app.** It only
has rights on its own resource group, so someone who may create role definitions (a subscription owner) gives
it a narrow role on the one shared environment. It can read the environment, put apps in it and manage its
managed certificates, and nothing else, so the Hub's pipeline cannot touch what else runs there. Run once:

```bash
ENV_ID=$(az containerapp env show -g rg-kc-dash -n kc-dash-env --query id -o tsv)

az role definition create --role-definition "{
  \"Name\": \"Container Apps environment user\",
  \"Description\": \"Read an environment, join it with an app, manage its managed certificates.\",
  \"Actions\": [
    \"Microsoft.App/managedEnvironments/read\",
    \"Microsoft.App/managedEnvironments/join/action\",
    \"Microsoft.App/managedEnvironments/managedCertificates/*\"
  ],
  \"AssignableScopes\": [\"$ENV_ID\"]
}"

SP=$(az ad sp show --id "$(gh variable get AZURE_CLIENT_ID_DEVELOP --repo contest-keeper/ck-hub)" --query id -o tsv)
az role assignment create --assignee-object-id "$SP" --assignee-principal-type ServicePrincipal \
  --role "Container Apps environment user" --scope "$ENV_ID"
```

If the deploy still stops with `AuthorizationFailed` and names an action, add that action to the role. Moving
the Hub to another environment replaces the Container App: its Azure address changes and the Hub is down for
a few minutes, so do it on develop first.

## The website's name

Cloudflare serves the site. `WEBSITE_DOMAIN` (develop: `dev.contestkeeper.com`) is the public name; when it,
`cloudflare_zone_id` and `cloudflare_account_id` are set, the deploy makes, in Cloudflare:

- a proxied CNAME for the public name (it must be proxied for the Worker route to run; its target does not matter),
- a Worker with the built site uploaded as static assets, and the security headers for them, and
- a route that sends the public name to that Worker.

Requests for files are served by Cloudflare without running the Worker's script, so they are free and do not count
toward the free plan's 100,000 Worker requests a day. The script runs only for a path with no file: it fetches
`/downloads/<folder>/latest.json` from the storage account's static website (the Forge pipelines still write it there,
and the develop site shows that version) and answers anything else with the site's 404 page. Plain HTTP for files is
redirected by the zone's **Always Use HTTPS** setting (SSL/TLS > Edge Certificates), which must stay on. Production
works the same way, on `contestkeeper.com`: the website repository's `production.yml` deploys it from `main`.

What the deploy needs, in the calling repository (`ck-website`): the variables `CLOUDFLARE_ZONE_ID`,
`CLOUDFLARE_ACCOUNT_ID` and `WEBSITE_DOMAIN` (none is secret) and, in the GitHub environment being deployed, the secret
`CLOUDFLARE_API_TOKEN`. The token needs Zone > DNS > Edit and Zone > Workers Routes > Edit on that one zone, and
Account > Workers Scripts > Edit on the account, and nothing else.

## Mail

The Hub sends its sign-up and password-reset mail through Azure Communication Services Email. `mail_domain` in the
tfvars (develop: `mail.dev.contestkeeper.com`) turns it on, together with `cloudflare_zone_id` and `custom_domain`.
The sender is `noreply@<mail_domain>`. Use a subdomain of its own: the root domain's SPF record belongs to the
email forwarding, and a domain may have only one.

Once per subscription, someone who may change it registers the resource provider (the deploy identity cannot):

```bash
az provider register --namespace Microsoft.Communication --wait
```

What a deploy then does, in order: makes the Email Communication Service, the sender domain and the Communication
Service; makes the four records Azure asks for in Cloudflare (an ownership TXT, an SPF TXT and two DKIM CNAMEs);
waits a minute; starts the four verifications with `az rest` and waits, at most ten minutes, until all are
`Verified`; links the domain to the Communication Service; and gives the Container App the endpoint, the sender and
the access key. The key is a Key Vault secret (`mail-key`) that the Container App reads with the Hub's identity, and
reaches the Hub only as the environment variable `CK_ACS_KEY`. Azure reports it on the Communication Service itself,
so it is also in the Terraform state, which is private.

To look at a verification by hand:

```bash
az rest --method get --url "https://management.azure.com$(terraform output -raw mail_domain_id)?api-version=2023-04-01" --query "properties.verificationStates"
```

Mail is sent per mail, a fraction of a cent each, with no fixed fee. A mail that cannot be sent is logged by the Hub
with its error and dropped; look in the Container App's console log.

## Optional settings

All are off until set, and none changes a running environment by itself. Set them in the environment's tfvars file (they
are not secrets).

| Variable | What it does |
|---|---|
| `alert_email` | In production the deploy passes the GitHub environment variable `ALERT_EMAIL` and warns in the deploy log ("ALERT_EMAIL not set: production alerts are off") when it is empty, because then there are no alerts. Makes `alerts.tf`: an action group that mails this address, and metric alerts for 5xx answers of the Hub and the proxy, queue dead letters and backlog, Cosmos DB 429 and storage egress (`alert_egress_gb_per_hour`, default 2 GB an hour). There is no restart alert: Azure's `RestartCount` is a lifetime counter. |
| `mail_dmarc_policy`, `mail_dmarc_report_address` | Publishes `_dmarc.<mail_domain>` with strict alignment and this policy (`none`, `quarantine`, `reject`). Start with `quarantine`. Leave empty on a domain that already has a DMARC record. Clearing it later, once Terraform has made or adopted the record, plans to delete `_dmarc.<mail_domain>` and the domain has no DMARC policy until the setting is restored; to keep the record in Cloudflare without Terraform, remove it from the state first (`terraform state rm`). |
| `zone_domain` | Production only (`contestkeeper.com`). Makes the records and settings of the whole zone (`zone.tf`): `_dmarc.<zone_domain>` with `p=reject` (the apex sends no mail; its MX is Cloudflare Email Routing), CAA records for DigiCert (the Azure managed Hub certificates) and Cloudflare's CAs, DNSSEC (Cloudflare is the registrar, so it publishes the DS record), and `www` redirecting to the apex. Develop shares the zone and must leave it empty, or the two states overwrite each other. `mail_dmarc_report_address` is used as `rua` here too. The production token then also needs Zone → Single Redirect → Edit. |
| `recordings_max_age_days` | A storage rule that deletes blobs under `recordings/` after this many days: a backstop for the Hub's own clean-up. Set it above the longest retention an organizer can choose. The `recordings` container is in the downloads storage account, whose blob soft delete keeps every deleted blob, expired recordings included, recoverable for `soft_delete_days` (14 by default, 1 in develop) before it is gone for good. |
| `soft_delete_days` | How long a deleted or replaced blob, and a deleted container, in the downloads account can be restored. Default 14; `develop.tfvars` sets 1 so replaced images and installers stop costing money after a day. Production does not set it. A change applies to later deletions only: blobs already soft-deleted keep the expiry they were given. |
| `log_daily_quota_gb` | Daily cap of the log workspace; applies only when the Hub makes its own workspace (`shared_environment_name` empty), not in a shared environment. Past it Azure drops logs for the rest of the day, Key Vault audit events included. |
| `monthly_budget` | A budget that mails the owners and contributors of the group. It warns a day late and stops nothing. `alert_email` only adds selected metric alerts (5xx, queue, Cosmos 429, egress): a partial warning, since costs can pass the budget without crossing any of those thresholds. |

## How long the infrastructure keeps data

What Terraform keeps, and for how long. The privacy notice and the records of processing quote these figures, so change
them together. `tests/retention.tftest.hcl` guards the two that a realistic edit could break.

| Where | What | How long |
|---|---|---|
| Cosmos DB | Everything the Hub stores: contests, events, handles | Terraform sets no expiry: the Hub deletes by the retention an organiser sets (up to 365 days). |
| Cosmos DB backup | Continuous backup | 7 days of history, then it is gone (`backup.tftest.hcl`). |
| Recordings container | Screen recordings and snapshots | Until the Hub deletes them. Storage has a backstop rule only when `recordings_max_age_days` is set: not in production, 3 days in develop. In production it must stay unset or at least 365, or storage deletes recordings the Hub still keeps. |
| Downloads storage, soft delete | A deleted or replaced blob, and a deleted container | `soft_delete_days`: 14 days in production (the default), 1 day in develop. Do not lower it in production: it is the way back from a mistaken or malicious delete. |
| Service Bus queue `reports` | What sticks sent while the Hub could not take it | 14 days, then the message is dead-lettered (an alert fires, when `alert_email` is set). Dead letters have no expiry: someone has to read and delete them. |
| Log Analytics | The Hub's and the proxy's console logs, Key Vault audit events | 30 days. A daily cap (`log_daily_quota_gb`) drops logs past it. |
| Key Vault | Deleted secrets and keys | 30 days, then purged; purge protection is on, so nobody can purge sooner. |

## Deploying from your own PC instead

```sh
cd infra/azure
cp backend.hcl.example backend.hcl && cp terraform.tfvars.example terraform.tfvars   # fill in; backend key = ck-hub-<environment>.tfstate
az login
terraform init -backend-config=backend.hcl
terraform plan -var-file=environments/develop.tfvars     # or production.tfvars
```

## Design choices worth knowing

- **No keys anywhere.** The Cosmos DB account has key sign-in switched off (`local_authentication_enabled = false`).
  Only the Hub's identity signs in, with an Azure AD token and a data role, so there is no database password to
  keep or rotate. The account has `prevent_destroy`, so a plan that would replace it and its data fails.
- **The Hub's identity replaces keys.** The Container App has a user-assigned identity. Its roles are listed in the table above. The Hub no longer gets the storage account key: it signs
  download and upload links with a user delegation key of this identity, and says so in its log at start
  (`storage self-test: ... accepts the links`). Rollback: revert the change that removed `CK_DOWNLOAD_KEY` and deploy.
  Terraform's `moved` blocks stay until a plan against every environment's state shows nothing to move (the
  production environment has not been deployed yet, so it cannot be checked from here).
- **Public endpoints, Entra-only keys.** Key Vault, Cosmos DB, both storage accounts and Service Bus answer on public
  addresses: Container Apps on the Consumption plan have no stable outgoing address to allow-list, and Service Bus
  Basic has no network rules. What guards them is that account keys are off (Cosmos, storage, Service Bus) or kept
  away from the Hub (Key Vault), and most roles are scoped to one container, queue, secret or database. The wider ones are: the publish identity's Reader on the resource group, the Hub's Cosmos DB data role on the account, and the Hub's Storage Blob Delegator on the storage account. The access key of the
  mail service is the exception; it lives in a Container App secret and in the state.
- **One Hub copy.** Login lockouts live in memory, so more than one copy would let an attacker try the
  passwords on each. Do not raise `max_replicas` before that state moves into Cosmos DB.
- **Updating the Hub** is running the workflow with a new version. Rolling back is running it with the old one.
- **A deploy that timed out** (45 minutes for the Hub, 30 for the website) can leave the Terraform state blob leased,
  and the next run then fails on the lock. Run `terraform force-unlock <lock id>` in that environment's `infra/` folder
  (the id is in the error), or break the lease: `az storage blob lease break --account-name <state account>
  --container-name tfstate-<environment> --blob-name <key> --auth-mode login`.
- **Destroying.** The Cosmos DB account has `prevent_destroy`, so `terraform destroy` stops at it. To delete the
  data on purpose, remove that `lifecycle` block in `infra/azure/cosmos.tf` and apply, then destroy: this removes everything, including the data. If `outage_queue` is on, the Service Bus namespace in
  `infra/azure/queue.tf` has the same `prevent_destroy`: remove its `lifecycle` block too, which also deletes the
  messages waiting in the queue. The Key Vault (`azurerm_key_vault.this`) and the downloads storage account
  (`azurerm_storage_account.downloads`), both in `infra/azure/main.tf`, have `prevent_destroy` too: remove their
  `lifecycle` blocks as well, which deletes the secrets and the recordings kept there. Keep all of these safeguards
  for ordinary deployments. In production, `bootstrap.sh` also puts a `keep-data` lock (CanNotDelete) on the Cosmos
  account, the Key Vault, the Service Bus namespace and the downloads storage account; delete those first, or the
  destroy stays blocked. The Key Vault has purge protection, so its name stays reserved for 30 days.
- **The `keep-data` locks (production).** Terraform cannot make them (the deploy identity is a Contributor), so
  `bootstrap.sh production` does, as Owner, for the ones that exist: run it again after the first deploy. An ordinary
  deploy (a new image) only updates these resources and is not affected. A lock also blocks deleting anything under
  the locked resource, so these applies fail with `ScopeLocked` until the lock is off: turning contest mode off (it
  deletes the job's Cosmos role), removing the Codeforces keys (the Hub's roles on those secrets), turning
  `outage_queue` or `audit_logs` off, or removing a container or a diagnostic setting. Then:
  `az lock delete --name keep-data --resource <resource id>`, deploy, and run `bootstrap.sh production` again (or
  `az lock create --name keep-data --lock-type CanNotDelete --resource <resource id>`). Data inside the account
  (blobs, documents, messages, secrets) is not protected by a lock: soft delete, continuous backup and purge
  protection cover that.
