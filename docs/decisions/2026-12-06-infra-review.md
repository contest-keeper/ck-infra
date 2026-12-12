# Infra review of 2026-12-06: what needs a person

The review found problems in three groups. The code, workflow and script fixes are merged in this repository. What follows
cannot be done by a pull request here: it needs a setting in GitHub, Cloudflare or Azure, a spend decision, or a change
that has to be tried against a live subscription first. Each item says what is wrong, what to do and what it costs.

## Decide and do (security)

1. **The deploy identity is shared by four repositories.** One Entra application per environment holds Contributor and a
   conditioned role administrator on the whole resource group, and ck-hub, ck-infra, ck-forge and ck-website all sign in
   as it. Azure only checks the repository and the environment name, not which workflow ran, so anyone who can put a job
   on an allowed branch of any of the four, and pass the environment approval, gets all of it (read the production signing
   key from the Container App, the mail key, the Forge update key in the Key Vault, delete the group).
   - Done here: the publish workflow can use an upload-only identity (`ck-publish-<env>`, created by `bootstrap.sh`).
   - Every federated credential the template change affects must be listed before it is adopted, each with the subject it
     will then need: the deploy identity's credentials, the publish identity's credentials per environment (`bootstrap.sh`
     lists only the plain and the owner/repository-id forms), and the image publisher credential in `infra/azure/main.tf`
     (its subject must match the form `variables.tf` allows). Azure matches subjects exactly, so each one breaks if missed.
     `deploy-website.yml` signs in as the deploy identity too, but its workflow is not `deploy.yml`: give it its own
     credential (or identity), or binding the deploy credential to `deploy.yml` locks website deploys out.
   - To do: set `AZURE_PUBLISH_CLIENT_ID_<ENV>` after running `bootstrap.sh` again. Then add `job_workflow_ref` to the
     organisation's OIDC subject template and bind the deploy credential to `contest-keeper/ck-infra/.github/workflows/deploy.yml@refs/heads/main`,
     so a job a caller writes itself cannot sign in. Move the Forge update key's write path (ck-forge `signing-key` action)
     off the deploy identity onto its own vault or role.
2. **The develop pipeline holds Cloudflare tokens that can reach production.** A token is scoped to a zone and an account,
   not to a hostname. If develop and production share a zone (`dev.contestkeeper.com` and `contestkeeper.com`) and one
   Cloudflare account, the develop environment's token can rewrite production DNS and overwrite the production Worker.
   To do: give develop its own Cloudflare account and zone (a separate domain in the shared account is not enough: its token could still overwrite the production Worker), or remove that token's write access to the production Worker, and keep the production token only in the
   `production` environment.
3. **Reviewers of the `production` environment.** The guide says "add yourself". A required reviewer who can also trigger
   the deployment is a pause, not a second pair of eyes. Use a team of at least two with "prevent self-review" when there
   is a second maintainer. Also add a narrower `CODEOWNERS` entry for `.github/workflows/deploy*.yml`, `publish-download.yml`
   and `infra/**` (the team name is not known here).
4. **Hub addresses.** The Hub keeps its own public address next to the proxy, so a flood can skip the proxy and its queue.
   Done once the proxy serves the domain: the Hub app is then internal only. Originally: make the Hub app internal (`external_enabled = false`) and let the proxy call it over the environment's
   internal name. It changes the address the deploy health check uses and needs a trial on develop first.

## Decide (money and availability)

5. **Nothing stops a flood from costing money.** Compute is capped (one replica each) and Cosmos has a fixed throughput,
   but requests (about 0.40 USD per million after the free million) and storage downloads are billed by volume, and the
   budget only mails. Options: Cloudflare in front of the custom domain with a rate-limit rule (the Azure certificate is
   renewed by CNAME validation, which a proxied record hides, so plan the certificate first), a budget action that scales
   the proxy to zero, and `alert_email` (merged) for the 2 GB-an-hour egress and 5xx alerts.
6. **The free Workers plan serves 100,000 requests a day.** Past that the production website answers with an error for the
   rest of the day. Move production to a paid Workers plan or to Cloudflare Pages.
7. **Locks on the data.** The state group is locked by `bootstrap.sh`. Locks on Cosmos, the downloads storage, the Key
   Vault and Service Bus would stop a Contributor from deleting them, but they also block deleting their child resources
   and role assignments, which Terraform does on purpose now and then. Add them with `az lock create` once a plan shows
   nothing to remove. The destroy steps in `docs/azure.md` say to delete these locks first.
8. **Set the opt-in settings** per environment: `alert_email`, `mail_dmarc_policy` in production, `recordings_max_age_days`
   (above the longest retention an organizer can choose). See "Optional settings" in `docs/azure.md`.

## Simplifications waiting for a state check or another repository

These need a look at the real state, or a change in a caller, before they are safe. None is urgent.

- Delete `shared_environment_*` and the conditional `own_environment` code (about 60 lines). Nothing in this repository sets
  them; check both states first, and use a reverse `moved` block for the Log Analytics workspace and the environment.
- Delete `outage_queue` and `ingress_serves_domain` once both environments have applied with them on (the plan fails
  without `OUTAGE_QUEUE=true` anyway). The `count` on the queue and proxy resources goes away.
- Make the Hub image public and delete `registry_password`, its four blocks in `main.tf` and `ingress.tf`, and the
  `registry_token` secret in ck-hub's callers.
- One `AZURE_CLIENT_ID` environment variable instead of `AZURE_CLIENT_ID_DEVELOP` and `_PRODUCTION` (three workflows).
- One composite action for the checkout, Terraform setup, cache, login and init steps that `deploy.yml` and
  `deploy-website.yml` repeat; one place for the Terraform version.
- Per-environment loops in `bootstrap.sh` (it runs once per environment now) and the `REMOVE_OLD_STATE_ROLE` migration.
- `adopt-dns.tf` and `adopt-cloudflare.tf` ("delete once every environment has applied it once").
- A Cosmos custom role with item access only, scoped to the one container, instead of the built-in Data Contributor.
- The production guard checks `HUB_DOMAIN`, `MAIL_DOMAIN`, `CLOUDFLARE_ZONE_ID` and the signing key, but not
  `IMAGE_PUBLISHER_SUBJECT`: a caller without it would plan to destroy the image publisher identity. Add it to the guard
  when production uses one, or move these constants into the environment's tfvars (at the cost of the "another deployment
  only needs other variables" property).
- Show the production plan to the approver: plan in one job, apply in another that waits for the environment.
