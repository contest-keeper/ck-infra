# The site is plain files, so it is served from a storage account's static website endpoint. Azure Static
# Web Apps is not used because its regions are not allowed on the subscription this runs in.

resource "random_string" "suffix" {
  length  = 5
  upper   = false
  special = false
}

data "azurerm_resource_group" "this" {
  name = var.resource_group_name
}

resource "azurerm_storage_account" "site" {
  # Production's name already ends in "prod" (it keeps its Worker apart), so the environment is not repeated.
  # Microsoft's naming convention (st<workload><env><region><instance>); legacy_names keeps the older suffixed name.
  name                            = var.legacy_names ? "${var.name}${random_string.suffix.result}" : "st${trimsuffix(var.name, var.environment)}${var.environment}${var.region_code}001"
  resource_group_name             = data.azurerm_resource_group.this.name
  location                        = data.azurerm_resource_group.this.location
  account_tier                    = "Standard"
  account_replication_type        = "LRS"
  account_kind                    = "StorageV2"
  min_tls_version                 = "TLS1_2"
  https_traffic_only_enabled      = true
  allow_nested_items_to_be_public = false
  # No account key can sign or read anything: deploys upload with the deploy identity (--auth-mode login)
  # and Terraform reads/configures the static website over Entra ID (storage_use_azuread = true).
  shared_access_key_enabled = false
  tags                      = var.tags

  # Sonar S6378: a managed identity of its own. It is free and nothing uses it yet.
  identity {
    type = "SystemAssigned"
  }

  lifecycle {
    # Azure refuses storage names over 24 characters; fail at plan time instead of mid-apply.
    precondition {
      condition     = length(var.legacy_names ? "${var.name}xxxxx" : "st${trimsuffix(var.name, var.environment)}${var.environment}${var.region_code}001") <= 24
      error_message = "The storage name would be longer than 24 characters: shorten name or region_code."
    }
  }
}

resource "azurerm_storage_account_static_website" "site" {
  storage_account_id = azurerm_storage_account.site.id
  index_document     = "index.html"
  error_404_document = "index.html"
}

# ---------------------------------------------------------------- the public name

locals {
  proxy_site = var.public_hostname != "" && var.cloudflare_zone_id != "" && var.cloudflare_account_id != ""
}

# Cloudflare's proxy answers on the public name, and a small Worker fetches the page from the storage endpoint.
# Storage only answers to its own host name, and rewriting the Host header with a rule is not allowed on every
# Cloudflare plan, so the Worker makes the request itself. It checks the storage certificate like any browser.
# The record must be proxied for the Worker to run; where it points does not matter.
resource "cloudflare_dns_record" "site" {
  count   = local.proxy_site ? 1 : 0
  zone_id = var.cloudflare_zone_id
  name    = var.public_hostname
  type    = "CNAME"
  content = azurerm_storage_account.site.primary_web_host
  ttl     = 1
  proxied = true
  comment = "Contest Keeper website (${var.name}), made by Terraform"
}

resource "cloudflare_workers_script" "site" {
  count       = local.proxy_site ? 1 : 0
  account_id  = var.cloudflare_account_id
  script_name = "ck-website-${var.name}"
  main_module = "worker.js"
  content     = <<-EOT
    // Serves the website from its storage endpoint under the public name. Made by Terraform.
    export default {
      async fetch(request) {
        const url = new URL(request.url);
        // Over plain HTTP anyone on the path could swap the download links.
        if (url.protocol === "http:") {
          url.protocol = "https:";
          return Response.redirect(url.toString(), 301);
        }
        url.hostname = "${azurerm_storage_account.site.primary_web_host}";
        url.port = "";
        const answer = await fetch(new Request(url, request));
        const response = new Response(answer.body, answer);
        // Browsers then never ask for this name over plain HTTP again.
        response.headers.set("Strict-Transport-Security", "max-age=31536000");
        // The storage endpoint cannot set headers, so this is the only place that can. No CSP here: the page's
        // own scripts and styles belong to ck-website, and a policy made without them would break the site.
        response.headers.set("X-Content-Type-Options", "nosniff");
        response.headers.set("X-Frame-Options", "DENY");
        response.headers.set("Referrer-Policy", "strict-origin-when-cross-origin");
        response.headers.set("Permissions-Policy", "camera=(), microphone=(), geolocation=()");
        return response;
      },
    };
  EOT
}

resource "cloudflare_workers_route" "site" {
  count   = local.proxy_site ? 1 : 0
  zone_id = var.cloudflare_zone_id
  pattern = "${var.public_hostname}/*"
  script  = cloudflare_workers_script.site[0].script_name
}
