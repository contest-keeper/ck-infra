variable "name" {
  description = "Short name used in resource names. Lowercase letters and digits. The same in every environment: each one has its own subscription."
  type        = string
  default     = "ckhub"

  validation {
    condition     = can(regex("^[a-z0-9]{3,12}$", var.name))
    error_message = "Use 3 to 12 lowercase letters or digits."
  }
}

variable "environment" {
  description = "The environment in resource names: dev, test or prod (Microsoft's abbreviations). Not used while legacy_names is on."
  type        = string
  default     = "dev"

  validation {
    condition     = contains(["dev", "test", "prod"], var.environment)
    error_message = "Use dev, test or prod."
  }
}

variable "region_code" {
  description = "Short region code in resource names, for example plc for Poland Central. Empty: no region part. Changing it renames, so deletes and remakes, every resource."
  type        = string
  default     = ""

  validation {
    condition     = can(regex("^[a-z]{0,4}$", var.region_code))
    error_message = "Use up to 4 lowercase letters."
  }
}

variable "legacy_names" {
  description = "Keep the resource names made before the Microsoft naming convention (they end in a random suffix). Azure cannot rename a Cosmos account, Key Vault, storage account, Service Bus namespace or Container App: a different name deletes the resource and makes a new one, with its data lost. An environment that already exists keeps this on until it is moved on purpose."
  type        = bool
  default     = false
}

variable "resource_group_name" {
  description = "The resource group bootstrap.sh made for the Hub (it makes rg-ckhub in each subscription). Everything is created inside it, in its region."
  type        = string
  default     = "rg-ckhub"
}

variable "image" {
  description = "The Hub image to run, for example ghcr.io/contest-keeper/ck-hub:0.1.0. Pin a version; avoid latest."
  type        = string

  validation {
    condition     = can(regex("^ghcr\\.io/contest-keeper/ck-hub:[0-9A-Za-z._-]+$", var.image))
    error_message = "Use an image from ghcr.io/contest-keeper/ck-hub with a tag."
  }
}

variable "hub_cpu" {
  description = "CPU of the Hub container. The Hub used about 0.3 core for 500 simulated sticks (ck-hub docs/capacity.md), so 0.25 is too small for a big contest."
  type        = number
  default     = 0.5

  validation {
    condition     = contains([0.25, 0.5, 0.75, 1, 1.25, 1.5, 1.75, 2], var.hub_cpu)
    error_message = "Container Apps takes 0.25 to 2 vCPU in steps of 0.25."
  }
}

variable "hub_memory" {
  description = "Memory of the Hub container. Container Apps wants twice the vCPU, for example 0.5 vCPU with 1Gi."
  type        = string
  default     = "1Gi"

  validation {
    condition     = var.hub_memory == "${var.hub_cpu * 2}Gi"
    error_message = "Container Apps wants twice the vCPU in Gi: 0.25 vCPU with 0.5Gi, 0.5 with 1Gi, 1 with 2Gi."
  }
}

variable "min_replicas" {
  description = "0 lets the Hub sleep when idle (the first request then waits a few seconds). 1 keeps it always on."
  type        = number
  default     = 1

  validation {
    condition     = var.min_replicas == 0 || var.min_replicas == 1
    error_message = "The Hub keeps login lockouts in memory, so it runs as at most one copy: use 0 or 1."
  }
}

variable "outage_queue" {
  description = "Make the Service Bus queue and the proxy in front of the Hub, so what sticks send is kept while the Hub cannot take it. Turn it on (the GitHub environment variable OUTAGE_QUEUE=true) only after bootstrap.sh has run again in the subscription: before that the deploy identity may not give the queue roles, and the apply fails. Turning it off later is refused, because the namespace is protected."
  type        = bool
  default     = false
}

variable "ingress_min_replicas" {
  description = "0 lets the proxy in front of the Hub sleep when idle: the first requests then wait a few seconds, and a stick that gives up sends its events again but loses a heartbeat. 1 keeps it always on (about 6 USD a month)."
  type        = number
  default     = 0

  validation {
    condition     = var.ingress_min_replicas == 0 || var.ingress_min_replicas == 1
    error_message = "The proxy keeps its status history in memory, so it runs as at most one copy: use 0 or 1."
  }
}

variable "ingress_cpu" {
  description = "CPU of the proxy. Not yet load tested."
  type        = number
  default     = 0.25

  validation {
    condition     = contains([0.25, 0.5, 0.75, 1, 1.25, 1.5, 1.75, 2], var.ingress_cpu)
    error_message = "Container Apps takes 0.25 to 2 vCPU in steps of 0.25."
  }
}

variable "ingress_memory" {
  description = "Memory of the proxy. Container Apps wants twice the vCPU."
  type        = string
  default     = "0.5Gi"

  validation {
    condition     = var.ingress_memory == "${var.ingress_cpu * 2}Gi"
    error_message = "Container Apps wants twice the vCPU in Gi: 0.25 vCPU with 0.5Gi, 0.5 with 1Gi, 1 with 2Gi."
  }
}

variable "ingress_serves_domain" {
  description = "Lead custom_domain to the proxy instead of the Hub. Turn it on only after the proxy answers on its own address; the name and its certificate are moved, so it does not answer for some minutes."
  type        = bool
  default     = false

  validation {
    condition     = !var.ingress_serves_domain || var.outage_queue
    error_message = "The domain can lead to the proxy only when outage_queue is on."
  }
}

variable "tags" {
  description = "Tags for every resource."
  type        = map(string)
  default     = { project = "contest-keeper", component = "hub" }
}

variable "registry_password" {
  description = "A GitHub token with read:packages, so the Container App can pull a private image. Leave empty for a public image."
  type        = string
  default     = ""
  sensitive   = true
}

variable "config_signing_key" {
  description = "The secret key the Hub signs stick settings with (the Hub's CK_CONFIG_SIGNING_KEY): the base64 seed that `cargo run -p ck-crypto --example config_key` in ck-protocol prints. Keep it in the GitHub secret CK_CONFIG_SIGNING_KEY and never in git. Leave empty and the Hub cannot sign, so Forge can only make sticks for images that accept unsigned settings. It is written to the Key Vault with a write-only value, so the Terraform state never holds it (secrets.tf)."
  type        = string
  default     = ""
  sensitive   = true
}

variable "codeforces_key" {
  description = "Codeforces API key (the Hub's CK_CODEFORCES_KEY), so the Hub can read private gym and group rounds. Optional: with codeforces_secret empty the Hub reads public rounds only, as before. Keep it in the GitHub secret CK_CODEFORCES_KEY and never in git. It is written to the Key Vault with a write-only value, so the state never holds it (secrets.tf). Set both or neither."
  type        = string
  default     = ""
  sensitive   = true
}

variable "codeforces_secret" {
  description = "Codeforces API secret that goes with codeforces_key (the Hub's CK_CODEFORCES_SECRET). GitHub secret CK_CODEFORCES_SECRET."
  type        = string
  default     = ""
  sensitive   = true

  # The Hub refuses to start with only one of the two, so stop the plan instead of a broken revision.
  validation {
    condition     = (var.codeforces_key == "") == (var.codeforces_secret == "")
    error_message = "Set both codeforces_key and codeforces_secret, or neither."
  }
}

variable "custom_domain" {
  description = "A hostname the Hub also answers on, for example hub-dev.contestkeeper.com (one label under the zone, so Cloudflare's free certificate covers it when proxied). Azure makes and renews its certificate. The DNS records in docs/azure.md must exist before this is applied. Leave empty to use only Azure's own address."
  type        = string
  default     = ""

  validation {
    condition     = var.custom_domain == "" || can(regex("^([a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?\\.){2,}[a-z]{2,}$", var.custom_domain))
    error_message = "Use a lowercase hostname with at least three labels, such as hub-dev.contestkeeper.com. The domain itself (contestkeeper.com) is refused: its record is the website's."
  }
}

variable "cloudflare_zone_id" {
  description = "The Cloudflare zone that holds custom_domain. When both are set, Terraform makes the CNAME and the asuid TXT record there; leave empty to make them yourself. Not a secret."
  type        = string
  default     = ""

  validation {
    condition     = var.cloudflare_zone_id == "" || can(regex("^[0-9a-f]{32}$", var.cloudflare_zone_id))
    error_message = "A Cloudflare zone id is 32 lowercase hex characters (domain Overview page, API section)."
  }
}

variable "shared_environment_name" {
  description = "Name of an existing Container Apps environment to run the Hub in, instead of making one. The deploy identity needs the join permission on it (docs/azure.md). Leave empty to make the Hub its own environment."
  type        = string
  default     = ""
}

variable "shared_environment_resource_group" {
  description = "The resource group of shared_environment_name."
  type        = string
  default     = ""

  validation {
    condition     = var.shared_environment_name == "" || var.shared_environment_resource_group != ""
    error_message = "Name the resource group of the shared environment too."
  }
}

variable "mail_domain" {
  description = "The domain the Hub sends mail from, for example mail.dev.contestkeeper.com. Mail is set up only when this, cloudflare_zone_id and custom_domain are all set; leave empty for no mail. Each environment needs its own."
  type        = string
  default     = ""

  validation {
    condition     = var.mail_domain == "" || can(regex("^([a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?\\.){2,}[a-z]{2,}$", var.mail_domain))
    error_message = "Use a lowercase subdomain with at least three labels, such as mail.dev.contestkeeper.com. The root domain keeps the SPF record of the mail forwarding."
  }

  validation {
    condition     = var.mail_domain == "" || var.mail_domain != var.custom_domain
    error_message = "mail_domain and custom_domain must differ: they own different DNS records."
  }
}

variable "mail_dmarc_policy" {
  description = "Publishes a DMARC record for mail_domain with this policy: none, quarantine or reject (strict alignment, so only mail the Hub signs for the domain passes). Receivers then act on mail forged from noreply@mail_domain. Start with quarantine. Empty makes no record (the default), for a domain that already has one."
  type        = string
  default     = ""

  validation {
    condition     = contains(["", "none", "quarantine", "reject"], var.mail_dmarc_policy)
    error_message = "Use none, quarantine or reject, or leave empty for no DMARC record."
  }
}

variable "hub_behind_cloudflare" {
  description = "Proxies the Hub's name through Cloudflare with an Origin CA certificate and lets only Cloudflare reach the proxy app (hub_cloudflare.tf). Needs custom_domain, cloudflare_zone_id, the proxy (outage_queue, ingress_serves_domain) and hub_origin_cert_pem / hub_origin_key_pem. A new name must be deployed once with this off first."
  type        = bool
  default     = false
}

# Source: https://www.cloudflare.com/ips-v4 (2026-12-20). Container Apps ingress is IPv4 only, so Cloudflare reaches it
# over IPv4 and the IPv6 list (https://www.cloudflare.com/ips-v6) is not needed. Check the list when Cloudflare announces
# a change: a missing range turns away the visitors that data centre serves.
variable "cloudflare_ipv4_ranges" {
  description = "Cloudflare's published IPv4 ranges: the only addresses allowed to reach the proxy app when hub_behind_cloudflare is on."
  type        = list(string)
  default = [
    "173.245.48.0/20",
    "103.21.244.0/22",
    "103.22.200.0/22",
    "103.31.4.0/22",
    "141.101.64.0/18",
    "108.162.192.0/18",
    "190.93.240.0/20",
    "188.114.96.0/20",
    "197.234.240.0/22",
    "198.41.128.0/17",
    "162.158.0.0/15",
    "104.16.0.0/13",
    "104.24.0.0/14",
    "172.64.0.0/13",
    "131.0.72.0/22",
  ]

  validation {
    # An empty list would add no restriction at all: the proxy would accept anyone.
    condition     = length(var.cloudflare_ipv4_ranges) > 0 && alltrue([for r in var.cloudflare_ipv4_ranges : can(cidrhost(r, 0)) && !strcontains(r, ":")])
    error_message = "Give at least one IPv4 range in CIDR form, such as 173.245.48.0/20."
  }
}

# The Origin CA certificate of custom_domain and its key, made once by hand in the Cloudflare dashboard (docs/azure.md).
variable "hub_origin_cert_pem" {
  description = "The Cloudflare Origin CA certificate of custom_domain, PEM. Used only with hub_behind_cloudflare. From the environment secret HUB_ORIGIN_CERT_PEM."
  type        = string
  default     = ""
  sensitive   = true
}

variable "hub_origin_key_pem" {
  description = "The private key of hub_origin_cert_pem, PEM, unencrypted. From the environment secret HUB_ORIGIN_KEY_PEM."
  type        = string
  default     = ""
  sensitive   = true
}

variable "cloudflare_hub_hosts" {
  description = "The Hub names of every environment that may sit behind Cloudflare. Used only with zone_domain (production), which owns the zone's rules for them: Full (strict) TLS, no browser check, no managed WAF or rate limit on stick paths."
  type        = list(string)
  default     = []
}

variable "cloudflare_website_hosts" {
  description = "The website names of every environment (for example contestkeeper.com and dev.contestkeeper.com). Used only with zone_domain (production), which owns the zone's redirect rules: plain HTTP to these names is redirected to HTTPS."
  type        = list(string)
  default     = []

  validation {
    condition     = alltrue([for h in var.cloudflare_website_hosts : can(regex("^([a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?\\.)+[a-z]{2,}$", h))])
    error_message = "Use lowercase hostnames such as dev.contestkeeper.com."
  }
}

variable "zone_domain" {
  description = "The Cloudflare zone's own domain, for example contestkeeper.com. Set in one environment only (production): it then owns the records and settings of the whole zone (zone.tf). Empty in every other environment, which share the zone."
  type        = string
  default     = ""

  validation {
    condition     = var.zone_domain == "" || can(regex("^[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?\\.[a-z]{2,}$", var.zone_domain))
    error_message = "Use the registered domain itself, such as contestkeeper.com."
  }
}

variable "mail_dmarc_report_address" {
  description = "A mailbox that receives the aggregate DMARC reports (rua), for the mail_domain record and, where zone_domain is set, the apex one. Cloudflare DMARC Management gives one for free. Empty asks for none."
  type        = string
  default     = ""

  validation {
    condition     = var.mail_dmarc_report_address == "" || can(regex("^[A-Za-z0-9._+-]+@[A-Za-z0-9.-]+\\.[A-Za-z]{2,}$", var.mail_dmarc_report_address))
    error_message = "Use one mailbox address, such as dmarc@contestkeeper.com."
  }
}

variable "image_publisher_subject" {
  description = "The GitHub OIDC subject allowed to upload images to the downloads container, for example repo:contest-keeper/ck-os:environment:develop or :environment:production (use the form GitHub shows in the token when the organisation uses repository ids). Leave empty to make no publisher identity."
  type        = string
  default     = ""

  validation {
    condition     = var.image_publisher_subject == "" || can(regex("^repo:contest-keeper(@[0-9]+)?/ck-os(@[0-9]+)?:environment:(develop|production)$", var.image_publisher_subject))
    error_message = "Use the subject of an environment of contest-keeper/ck-os: repo:contest-keeper/ck-os:environment:develop or :production, or the form with owner and repository ids."
  }
}

variable "recordings_max_age_days" {
  description = "A backstop for the Hub's own clean-up: blobs in the recordings container older than this many days (since last change) are deleted by storage itself. Set it above the longest retention an organizer can choose, or recordings the Hub still keeps are lost. 0 (the default) makes no rule."
  type        = number
  default     = 0

  validation {
    condition     = var.recordings_max_age_days >= 0 && var.recordings_max_age_days == floor(var.recordings_max_age_days)
    error_message = "Use a whole number of days, or 0 for no rule."
  }
}

variable "downloads_max_age_days" {
  description = "Delete blobs in the downloads container older than this many days (since last change). Intended for develop so old installers and images do not accumulate. 0 (the default) makes no rule."
  type        = number
  default     = 0

  validation {
    condition     = var.downloads_max_age_days >= 0 && var.downloads_max_age_days == floor(var.downloads_max_age_days)
    error_message = "Use a whole number of days, or 0 for no rule."
  }
}

variable "soft_delete_days" {
  description = "How many days a deleted or overwritten blob, and a deleted container, in the downloads storage account can still be restored. Production keeps the default of 14: recordings are evidence. Develop sets 1, because every replaced image and installer there is paid for until the soft delete ends."
  type        = number
  default     = 14

  validation {
    condition     = var.soft_delete_days >= 1 && var.soft_delete_days <= 365 && var.soft_delete_days == floor(var.soft_delete_days)
    error_message = "Use a whole number of days from 1 to 365: Azure keeps at least one day of soft delete here."
  }
}

variable "alert_email" {
  description = "An address that Azure mails when something looks wrong: the Hub or the proxy restarts or answers 5xx, the queue holds dead letters or a backlog, Cosmos DB throttles (429) or runs above 80 percent of its throughput, or storage sends out a lot of data. Empty (the default) makes no alerts. Not a secret."
  type        = string
  default     = ""

  validation {
    condition     = var.alert_email == "" || can(regex("^[A-Za-z0-9._+-]+@[A-Za-z0-9.-]+\\.[A-Za-z]{2,}$", var.alert_email))
    error_message = "Use one mailbox address, such as ops@contestkeeper.com."
  }
}

variable "alert_egress_gb_per_hour" {
  description = "Storage alert: GB sent out of the downloads account in one hour. A download flood costs money by the GB, and the budget only warns a day later. Used only with alert_email."
  type        = number
  default     = 2

  validation {
    condition     = var.alert_egress_gb_per_hour > 0
    error_message = "Use a number above 0."
  }
}

variable "log_daily_quota_gb" {
  description = "The most the Hub's log workspace takes in per day, in GB. -1 is no limit. Past it, logs (the Key Vault audit events too) are dropped until the next day."
  type        = number
  default     = -1
}

variable "audit_logs" {
  description = "Sends who wrote or deleted data in Cosmos DB, the downloads storage, Service Bus and mail to the log workspace. Off saves the ingestion (develop); production turns it on."
  type        = bool
  default     = false
}

variable "monthly_budget" {
  description = "A monthly cost budget for this environment's resource group, in the billing currency. Above 0 makes a budget that mails the owners and contributors of the group at 80 percent (forecast) and 100 percent. 0 makes none."
  type        = number
  default     = 0

  validation {
    condition     = var.monthly_budget >= 0
    error_message = "The budget cannot be negative. 0 makes none."
  }
}

variable "budget_start_date" {
  description = "When the budget starts, as 2026-12-01T00:00:00Z: the first day of a month, not before the current month. Empty (the default) uses the month the budget is first made in, which is then kept. Used only with monthly_budget."
  type        = string
  default     = ""

  validation {
    condition     = var.budget_start_date == "" || can(regex("^[0-9]{4}-(0[1-9]|1[0-2])-01T00:00:00Z$", var.budget_start_date))
    error_message = "Use the first day of a month, such as 2026-12-01T00:00:00Z."
  }
}

variable "legal_url" {
  description = "Where the privacy notice and the terms are published; the Hub links to /privacy/ and /terms/ below it. Empty: no links."
  type        = string
  default     = ""

  validation {
    condition     = var.legal_url == "" || can(regex("^https://[a-z0-9.-]+(/[a-z0-9-]+)*$", var.legal_url))
    error_message = "Use an https address without a trailing slash, such as https://contestkeeper.com/legal."
  }
}

variable "cosmos_autoscale_max_throughput" {
  description = "The most RU/s the Hub's Cosmos database may scale to, in thousands from 1000 to 1000000. null (the default) keeps a manual 1000 RU/s, the free amount. With autoscale Azure bills each hour at the highest RU/s used (at least 10 percent of this) at 1.5 times the manual price, less the 1000 RU/s free tier. Switching between manual and autoscale, either way, is not done by Terraform (the azurerm provider refuses or Azure rejects it): run `az cosmosdb sql database throughput migrate` first, then apply."
  type        = number
  default     = null

  validation {
    # Azure takes an autoscale maximum only in steps of 1000 between 1000 and 1000000; catching it here fails the
    # plan instead of the apply. The ternary, not ||, because Terraform before 1.12 evaluates both sides of || and
    # a comparison with null is an error.
    condition = var.cosmos_autoscale_max_throughput == null ? true : (
      var.cosmos_autoscale_max_throughput >= 1000 && var.cosmos_autoscale_max_throughput <= 1000000 &&
      var.cosmos_autoscale_max_throughput % 1000 == 0
    )
    error_message = "Use null for a manual 1000 RU/s, or a whole number of thousands from 1000 to 1000000."
  }
}

variable "contest_mode_enabled" {
  description = "Run a job that makes the Hub bigger around contests and normal size otherwise (contest_mode.tf)."
  type        = bool
  default     = false
}

variable "contest_hub_cpu" {
  description = "CPU of the Hub while a contest is near or running."
  type        = number
  default     = 1

  validation {
    condition     = contains([0.25, 0.5, 0.75, 1, 1.25, 1.5, 1.75, 2], var.contest_hub_cpu)
    error_message = "Container Apps takes 0.25 to 2 vCPU in steps of 0.25."
  }
}

variable "contest_hub_memory" {
  description = "Memory of the Hub while a contest is near or running. Twice the vCPU."
  type        = string
  default     = "2Gi"

  validation {
    condition     = var.contest_hub_memory == "${var.contest_hub_cpu * 2}Gi"
    error_message = "Container Apps wants twice the vCPU in Gi: 1 vCPU with 2Gi, 2 with 4Gi."
  }
}

variable "contest_lead_minutes" {
  description = "How long before a contest starts the Hub gets its bigger size."
  type        = number
  default     = 30

  validation {
    condition     = var.contest_lead_minutes >= 0 && var.contest_lead_minutes <= 1440 && floor(var.contest_lead_minutes) == var.contest_lead_minutes
    error_message = "Whole minutes, 0 to 1440."
  }
}

variable "contest_grace_minutes" {
  description = "How long after a contest ends the Hub keeps its bigger size."
  type        = number
  default     = 15

  validation {
    condition     = var.contest_grace_minutes >= 0 && var.contest_grace_minutes <= 1440 && floor(var.contest_grace_minutes) == var.contest_grace_minutes
    error_message = "Whole minutes, 0 to 1440."
  }
}

variable "contest_poll_cron" {
  description = "How often the contest-mode job runs. It reads the database and the judges, not the Hub, so it does not wake a Hub that sleeps; each run costs a few seconds of a small container."
  type        = string
  default     = "*/5 * * * *"
}
