# Production: the Hub and the proxy in front of it are always on, both at the smallest size. Names and domains are
# not set here: the names default in variables.tf and the domains come from the GitHub environment variables
# HUB_DOMAIN and MAIL_DOMAIN (see deploy.yml).
# Microsoft naming convention in Poland Central (owner decision, same as develop): names are <type>-ckhub-prod-plc-001,
# for example kv-ckhub-prod-plc-001 (21 of 24 characters) and stckhubprodplc001 (17 of 24). The region is the one of the
# resource group bootstrap.sh makes, so bootstrap production with polandcentral first. Production before this change
# (swedencentral, names ending in sgtzn) is deleted and remade, with its data.
# Only one Cosmos account per subscription gets the free tier (free_tier_enabled in cosmos.tf): the old Sweden account
# must be gone before the new one is created, or the apply fails.
legacy_names = false
environment  = "prod"
region_code  = "plc"
# D6: production never sleeps. min_replicas and ingress_min_replicas stay at 1, so nobody lowers them to save
# money (about 11-13 USD a month is accepted, budget 15). tests/production_never_sleeps.tftest.hcl fails if one is below 1.
min_replicas = 1
# The normal size, between contests. Around a contest the contest-mode job (contest_mode.tf) makes it bigger.
hub_cpu    = 0.25
hub_memory = "0.5Gi"
# From 30 minutes before a contest until 15 after it the Hub runs at 1 vCPU and 2Gi, for up to 100 sticks at a time.
# A 3-hour contest with 2 sticks made about 5000 requests, so 100 sticks make about 25 a second on average.
contest_mode_enabled = true
# The proxy is always on: one that has to wake can take longer than the 5 seconds a stick waits, and what the stick
# sent is then not queued.
ingress_min_replicas = 1
# The domain leads to the proxy from the first deploy, so what sticks send is queued while the Hub cannot take it.
# The plan fails unless the GitHub environment variable OUTAGE_QUEUE is true.
ingress_serves_domain = true
# About 4.5 GB of logs a month, under the 5 GB Log Analytics takes in for free. A burst can overshoot and be billed.
log_daily_quota_gb = 0.15
# Who wrote or deleted data (Cosmos control plane, blob writes and deletes, Service Bus operations, mail sent), into the
# same workspace. At today's traffic a few MB a day, inside the free 5 GB a month; develop leaves it off.
audit_logs = true
# Azure mails the owners and contributors of the resource group when the month's cost is forecast to pass this, and
# again when it does, in the billing currency of the subscription. It warns, it does not stop anything.
monthly_budget = 15
# The legal pages the Hub links to.
legal_url = "https://contestkeeper.com/legal"
# Production owns the records and settings of the whole Cloudflare zone (zone.tf): apex DMARC, CAA, DNSSEC, www. Develop
# shares the zone and must not set it.
zone_domain = "contestkeeper.com"
# The Hub names of both environments, for the zone's Cloudflare rules (zone.tf). They act only once a name is proxied
# (the GitHub environment variable HUB_BEHIND_CLOUDFLARE).
cloudflare_website_hosts = ["contestkeeper.com", "dev.contestkeeper.com"]
cloudflare_hub_hosts     = ["hub.contestkeeper.com", "hub-dev.contestkeeper.com"]
# Receivers quarantine mail forged from noreply@<MAIL_DOMAIN>.
mail_dmarc_policy = "quarantine"
# The Hub's database scales up to 4000 RU/s instead of refusing requests (429) past the free 1000 (owner, 2026-12-11).
# Idle it stays inside the free tier; a full month at 4000 would cost about 260 USD, far past monthly_budget. Switching
# an existing database from manual needs `az cosmosdb sql database throughput migrate` first (see variables.tf).
cosmos_autoscale_max_throughput = 4000
