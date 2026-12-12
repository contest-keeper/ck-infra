# Develop: its own small copy, asleep when nobody uses it. Names and domains are not set here: the names
# default in variables.tf and the domains come from the GitHub environment variables HUB_DOMAIN and
# MAIL_DOMAIN (see deploy.yml).
# Develop was rebuilt from zero on 2026-12-12 with Microsoft's naming convention (owner decision): names are
# <type>-ckhub-dev-plc-001 in Poland Central (the region part avoids the names a purge-protected Key Vault
# reserves for 30 days after a delete). Production still keeps its older suffixed names.
legacy_names = false
environment  = "dev"
region_code  = "plc"
min_replicas = 0
# The smallest size the Hub runs in. It sleeps when idle, so it costs little; a load test of the
# develop Hub is the only reason to raise it.
hub_cpu    = 0.25
hub_memory = "0.5Gi"
# A job makes the Hub bigger (1 vCPU, 2Gi, never asleep) from 30 minutes before a contest until 15 after it.
contest_mode_enabled = true
# The proxy in front of the Hub sleeps when idle. 1 keeps it always on, for about 6 USD a month.
ingress_min_replicas = 0
# The domain leads to the proxy, so what sticks send is queued while the Hub cannot take it.
ingress_serves_domain = true
# The goal for develop is under 5 a month in total: Azure mails the owners when it is forecast to pass.
monthly_budget = 5
# Delete test recordings after 3 days so dev storage does not accumulate.
recordings_max_age_days = 3
# Delete old dev installers and images after 7 days.
downloads_max_age_days = 7
# Deleted and replaced images and installers stay restorable for one day, not two weeks: develop pays for them.
soft_delete_days = 1
# The legal pages the Hub links to.
legal_url = "https://dev.contestkeeper.com/legal"
# Receivers quarantine mail forged from noreply@<MAIL_DOMAIN>.
mail_dmarc_policy = "quarantine"
# Caps what a crash loop or a request flood can cost in logs (the default is no cap). Past it, logs are dropped for the day.
log_daily_quota_gb = 0.15
# The Hub's database scales up to 4000 RU/s instead of refusing requests (429) past the free 1000 (owner, 2026-12-11).
# Hours at or below 1000 RU/s are free; only a load test that holds it above 1000 costs money (see variables.tf for
# the one-time switch from manual).
cosmos_autoscale_max_throughput = 4000
