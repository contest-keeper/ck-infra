# The site is served by Cloudflare as Worker static assets (below). The storage account stays for one file: the Forge
# pipelines write downloads/forge/latest.json to its $web container (publish-download.yml here, ck-forge release.yml),
# and the develop site shows that version. It can go once that file is published somewhere else.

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

  # Set on every answer of the site. The pages carry their own CSP in a meta tag (ck-website owns it, as it knows the
  # page's scripts); frame-ancestors cannot be set in a meta tag, so the header adds only that.
  security_headers = {
    # Browsers then never ask for this name over plain HTTP again.
    "Strict-Transport-Security" = "max-age=31536000"
    "X-Content-Type-Options"    = "nosniff"
    "X-Frame-Options"           = "DENY"
    "Referrer-Policy"           = "strict-origin-when-cross-origin"
    "Permissions-Policy"        = "camera=(), microphone=(), geolocation=()"
    "Content-Security-Policy"   = "frame-ancestors 'none'"
  }
}

# Cloudflare's proxy answers on the public name. The built site is uploaded to the Worker as static assets, which
# Cloudflare serves itself: those requests are free and do not count toward the Workers Free 100,000 a day. The script
# only runs for a path with no file: /downloads/*/latest.json, which the Forge pipelines still write to the storage
# account's $web, is fetched from there, and anything else gets the 404 page.
# The record must be proxied for the route to run; where it points does not matter.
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
  count              = local.proxy_site ? 1 : 0
  account_id         = var.cloudflare_account_id
  script_name        = "ck-website-${var.name}"
  main_module        = "worker.js"
  compatibility_date = "2026-12-01"
  assets = {
    directory = var.site_directory
    config = {
      # _headers format. Hashed build files never change, so browsers keep them for a year.
      headers            = "/*\n${join("", [for k, v in local.security_headers : "  ${k}: ${v}\n"])}/assets/*\n  Cache-Control: public, max-age=31536000, immutable\n"
      html_handling      = "auto-trailing-slash"
      not_found_handling = "404-page"
    }
  }
  bindings = [{ type = "assets", name = "ASSETS" }]
  # A configured value that changes with the files: without it a deploy that changes only files fails with "inconsistent
  # result after apply" on etag (cloudflare/terraform-provider-cloudflare#7532). 64 hex characters, under the 100 allowed.
  annotations = {
    workers_tag = sha256(join("", [for f in sort(fileset(var.site_directory, "**")) : "${f}${filesha256("${var.site_directory}/${f}")}"]))
  }
  content = <<-EOT
    // Runs only for paths with no static file. Made by Terraform.
    const HEADERS = ${jsonencode(local.security_headers)};
    export default {
      async fetch(request, env) {
        const url = new URL(request.url);
        // Over plain HTTP anyone on the path could swap the version the download buttons show. Files are redirected by
        // the zone's Always Use HTTPS, which runs before any Worker.
        if (url.protocol === "http:") {
          url.protocol = "https:";
          return Response.redirect(url.toString(), 301);
        }
        let answer;
        if (/^\/downloads\/[a-z0-9-]+\/latest\.json$/.test(url.pathname)) {
          url.hostname = "${azurerm_storage_account.site.primary_web_host}";
          url.port = "";
          answer = await fetch(new Request(url, request));
        } else {
          answer = await env.ASSETS.fetch(request);
        }
        // _headers only reaches files served without the script, so its answers get the same headers here.
        const response = new Response(answer.body, answer);
        for (const [name, value] of Object.entries(HEADERS)) response.headers.set(name, value);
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
