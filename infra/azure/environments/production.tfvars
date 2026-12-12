# Production: the Hub and the proxy in front of it are always on, both at the smallest size. Names and domains are
# not set here: the names default in variables.tf and the domains come from the GitHub environment variables
# HUB_DOMAIN and MAIL_DOMAIN (see deploy.yml).
# Names made before the Microsoft naming convention. Taking legacy_names out renames, so deletes and remakes,
# the Cosmos account, Key Vault, storage, Service Bus and Container Apps with their data (see variables.tf).
legacy_names = true
environment  = "prod"
# D6: production never sleeps. min_replicas and ingress_min_replicas stay at 1, so nobody lowers them to save
# money (about 11-13 USD a month is accepted, budget 15). tests/production_never_sleeps.tftest.hcl fails if one is below 1.
min_replicas = 1
# Sized for a launch of 10 to 20 sticks. Raise to 0.5 vCPU and 1Gi before a big contest: the Hub used about 0.3 core
# for 500 simulated sticks (ck-hub docs/capacity.md).
hub_cpu    = 0.25
hub_memory = "0.5Gi"
# The proxy is always on: one that has to wake can take longer than the 5 seconds a stick waits, and what the stick
# sent is then not queued.
ingress_min_replicas = 1
# The domain leads to the proxy from the first deploy, so what sticks send is queued while the Hub cannot take it.
# The plan fails unless the GitHub environment variable OUTAGE_QUEUE is true.
ingress_serves_domain = true
# About 4.5 GB of logs a month, under the 5 GB Log Analytics takes in for free. A burst can overshoot and be billed.
log_daily_quota_gb = 0.15
# Azure mails the owners and contributors of the resource group when the month's cost is forecast to pass this, and
# again when it does, in the billing currency of the subscription. It warns, it does not stop anything.
monthly_budget = 15
# The legal pages the Hub links to.
legal_url = "https://contestkeeper.com/legal"
# Receivers quarantine mail forged from noreply@<MAIL_DOMAIN>.
mail_dmarc_policy = "quarantine"
# The Hub's database scales up to 4000 RU/s instead of refusing requests (429) past the free 1000 (owner, 2026-12-11).
# Idle it stays inside the free tier; a full month at 4000 would cost about 260 USD, far past monthly_budget. Switching
# an existing database from manual needs `az cosmosdb sql database throughput migrate` first (see variables.tf).
cosmos_autoscale_max_throughput = 4000
