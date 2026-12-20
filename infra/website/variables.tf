variable "name" {
  description = "Short name used in resource names. Lowercase letters and digits, at most 14. Different in every environment: it names the Cloudflare Worker, and all environments share one Cloudflare account."
  type        = string
  default     = "ckweb"

  validation {
    condition     = can(regex("^[a-z0-9]{3,14}$", var.name))
    error_message = "Use 3 to 14 lowercase letters or digits."
  }
}

variable "resource_group_name" {
  description = "The resource group bootstrap.sh made for this environment. Everything is created inside it, in its region."
  type        = string
  default     = "rg-ckhub"
}

variable "tags" {
  description = "Tags for every resource."
  type        = map(string)
  default     = { project = "contest-keeper", component = "website" }
}

variable "public_hostname" {
  description = "The name the site answers on, for example dev.contestkeeper.com. The site is served there by a Cloudflare Worker with static assets. Needs cloudflare_zone_id and cloudflare_account_id. Empty: no Worker, so no site (only the storage account)."
  type        = string
  default     = ""

  validation {
    condition     = var.public_hostname == "" || can(regex("^([a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?\\.)+[a-z]{2,}$", var.public_hostname))
    error_message = "Use a lowercase hostname such as dev.contestkeeper.com."
  }
}

variable "cloudflare_zone_id" {
  description = "The Cloudflare zone that holds public_hostname. Not a secret. Leave empty to make no DNS record."
  type        = string
  default     = ""

  validation {
    condition     = var.cloudflare_zone_id == "" || can(regex("^[0-9a-f]{32}$", var.cloudflare_zone_id))
    error_message = "A Cloudflare zone id is 32 lowercase hex characters (domain Overview page, API section)."
  }
}

variable "cloudflare_account_id" {
  description = "The Cloudflare account that owns the Worker. Not a secret. Leave empty to make no Worker."
  type        = string
  default     = ""

  validation {
    condition     = var.cloudflare_account_id == "" || can(regex("^[0-9a-f]{32}$", var.cloudflare_account_id))
    error_message = "A Cloudflare account id is 32 lowercase hex characters."
  }
}

variable "legacy_names" {
  description = "Keep the storage name made before Microsoft's naming convention (it ends in a random suffix). A different name deletes the site's storage and makes a new one."
  type        = bool
  default     = false
}

variable "environment" {
  description = "The environment in resource names: dev, test or prod (Microsoft's abbreviations). Not used while legacy_names is on."
  type        = string
  default     = "dev"

  # Microsoft's environment abbreviations only, so every name reads the same way.
  validation {
    condition     = contains(["dev", "test", "prod"], var.environment)
    error_message = "Use dev, test or prod."
  }
}

variable "region_code" {
  description = "Short region code in resource names, for example plc for Poland Central. Empty: no region part."
  type        = string
  default     = ""

  # Storage names allow only lowercase letters and digits, and at most 24 characters in total.
  validation {
    condition     = can(regex("^[a-z]{0,4}$", var.region_code))
    error_message = "Use up to 4 lowercase letters."
  }
}

variable "site_directory" {
  description = "The built site (ck-website site/dist), uploaded to the Worker as static assets."
  type        = string

  # Without it the Worker would be deployed with no pages, and the live site would go blank.
  validation {
    condition     = fileexists("${var.site_directory}/index.html")
    error_message = "site_directory must hold the built site, with index.html at its top."
  }
}
