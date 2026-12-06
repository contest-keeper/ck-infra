variable "name" {
  description = "Short name used in resource names. Lowercase letters and digits. The same in every environment: each one has its own subscription."
  type        = string
  default     = "ckhub"

  validation {
    condition     = can(regex("^[a-z0-9]{3,12}$", var.name))
    error_message = "Use 3 to 12 lowercase letters or digits."
  }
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
}

variable "ingress_memory" {
  description = "Memory of the proxy. Container Apps wants twice the vCPU."
  type        = string
  default     = "0.5Gi"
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
  description = "The secret key the Hub signs stick settings with (the Hub's CK_CONFIG_SIGNING_KEY): the base64 seed that `cargo run -p ck-crypto --example config_key` in ck-protocol prints. Keep it in the GitHub secret CK_CONFIG_SIGNING_KEY and never in git. Leave empty and the Hub cannot sign, so Forge can only make sticks for images that accept unsigned settings. Like the database password it is kept in the Terraform state (private, Azure AD only)."
  type        = string
  default     = ""
  sensitive   = true
}

variable "custom_domain" {
  description = "A hostname the Hub also answers on, for example hub.dev.contestkeeper.com. Azure makes and renews its certificate. The DNS records in docs/azure.md must exist before this is applied. Leave empty to use only Azure's own address."
  type        = string
  default     = ""

  validation {
    condition     = var.custom_domain == "" || can(regex("^([a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?\\.)+[a-z]{2,}$", var.custom_domain))
    error_message = "Use a lowercase hostname such as hub.dev.contestkeeper.com."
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
    condition     = var.mail_domain == "" || can(regex("^([a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?\\.)+[a-z]{2,}$", var.mail_domain))
    error_message = "Use a lowercase domain such as mail.dev.contestkeeper.com."
  }
}

variable "image_publisher_subject" {
  description = "The GitHub OIDC subject allowed to upload images to the downloads container, for example repo:contest-keeper/ck-os:environment:develop or :environment:production (use the form GitHub shows in the token when the organisation uses repository ids). Leave empty to make no publisher identity."
  type        = string
  default     = ""
}

variable "alert_email" {
  description = "An address that Azure mails when something looks wrong: the Hub or the proxy restarts or answers 5xx, the queue holds dead letters or a backlog, Cosmos DB throttles (429), or storage sends out a lot of data. Empty (the default) makes no alerts. Not a secret."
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

variable "monthly_budget" {
  description = "A monthly cost budget for this environment's resource group, in the billing currency. Above 0 makes a budget that mails the owners and contributors of the group at 80 percent (forecast) and 100 percent. 0 makes none."
  type        = number
  default     = 0
}

variable "budget_start_date" {
  description = "When the budget starts, as 2026-12-01T00:00:00Z: the first day of a month, not before the current month. Empty (the default) uses the month the budget is first made in, which is then kept. Used only with monthly_budget."
  type        = string
  default     = ""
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
