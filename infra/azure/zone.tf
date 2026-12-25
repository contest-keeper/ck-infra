# Records and settings of the whole Cloudflare zone, not of one environment. Develop and production write to the same
# zone, so only the environment that sets zone_domain (production) owns them: two states would overwrite each other's
# single-per-zone objects (DNSSEC, a phase's ruleset), and two _dmarc records make DMARC invalid for the domain.

locals {
  manage_zone = var.zone_domain != "" && var.cloudflare_zone_id != ""

  # The apex sends no mail of its own: its MX and SPF are Cloudflare Email Routing (inbound forwarding only), and the Hub
  # sends from mail_domain, which has its own record. So anything else claiming to come from the domain is forged.
  zone_dmarc_value = join("; ", compact([
    "v=DMARC1",
    "p=reject",
    "sp=reject",
    "adkim=s",
    "aspf=s",
    var.mail_dmarc_report_address != "" ? "rua=mailto:${var.mail_dmarc_report_address}" : "",
  ]))

  # A CA not listed here cannot issue for the domain. DigiCert issues the Azure managed certificates of the Hub names.
  # Let's Encrypt, Google Trust Services and SSL.com issue Cloudflare's Universal SSL, Sectigo its backup certificates
  # (https://developers.cloudflare.com/ssl/reference/certificate-authorities/). "issue" also covers wildcards when no
  # "issuewild" record exists.
  caa_issuers = toset(["digicert.com", "letsencrypt.org", "pki.goog; cansignhttpexchanges=yes", "ssl.com", "sectigo.com"])
}

resource "cloudflare_dns_record" "zone_dmarc" {
  count   = local.manage_zone ? 1 : 0
  zone_id = var.cloudflare_zone_id
  name    = "_dmarc.${var.zone_domain}"
  type    = "TXT"
  content = local.zone_dmarc_value
  ttl     = 1
  comment = "DMARC of the apex domain, made by Terraform"
}

resource "cloudflare_dns_record" "caa" {
  for_each = local.manage_zone ? local.caa_issuers : toset([])
  zone_id  = var.cloudflare_zone_id
  name     = var.zone_domain
  type     = "CAA"
  ttl      = 1
  data = {
    flags = 0
    tag   = "issue"
    value = each.value
  }
  comment = "Allowed certificate authority, made by Terraform"
}

# Cloudflare is the registrar, so it publishes the DS record at the registry itself once signing is on.
resource "cloudflare_zone_dnssec" "this" {
  count   = local.manage_zone ? 1 : 0
  zone_id = var.cloudflare_zone_id
  status  = "active"
}

# www had no record at all (NXDOMAIN). Proxied, so the redirect rule below answers it; the target is never reached.
resource "cloudflare_dns_record" "www" {
  count   = local.manage_zone ? 1 : 0
  zone_id = var.cloudflare_zone_id
  name    = "www.${var.zone_domain}"
  type    = "CNAME"
  content = var.zone_domain
  ttl     = 1
  proxied = true
  comment = "Redirects to the apex, made by Terraform"
}

# The zone's only redirect ruleset (one per phase per zone): a redirect rule made in the dashboard would be replaced.
resource "cloudflare_ruleset" "redirects" {
  count   = local.manage_zone ? 1 : 0
  zone_id = var.cloudflare_zone_id
  name    = "redirects"
  kind    = "zone"
  phase   = "http_request_dynamic_redirect"

  rules = concat([{
    description = "www to the apex"
    expression  = "(http.host eq \"www.${var.zone_domain}\")"
    action      = "redirect"
    action_parameters = {
      from_value = {
        status_code           = 301
        preserve_query_string = true
        target_url = {
          expression = "concat(\"https://${var.zone_domain}\", http.request.uri.path)"
        }
      }
    }
    }],
    # Always Use HTTPS does not reach every answer of the Workers static assets site: http://dev.contestkeeper.com/ was
    # served from the cache with a 200. A redirect rule runs before the cache and the Worker, and costs no Worker request.
    length(var.cloudflare_website_hosts) == 0 ? [] : [{
      description = "Website: http to https"
      expression  = "(not ssl and http.host in {${join(" ", [for h in var.cloudflare_website_hosts : "\"${h}\""])}})"
      action      = "redirect"
      action_parameters = {
        from_value = {
          status_code           = 301
          preserve_query_string = true
          target_url = {
            expression = "concat(\"https://\", http.host, http.request.uri.path)"
          }
        }
      }
  }])
}

# ---------------------------------------------------------------- the Hub names behind Cloudflare (hub_cloudflare.tf)

# Free plan rules for the Hub names of every environment (cloudflare_hub_hosts). They act only on proxied traffic, so
# they are harmless before a Hub is proxied. Sticks and the Forge are programs (ureq user agent), not browsers: no
# check may challenge them, because a challenge is a page they cannot solve.
locals {
  hub_rules = local.manage_zone && length(var.cloudflare_hub_hosts) > 0
  hub_hosts = "{${join(" ", [for h in var.cloudflare_hub_hosts : "\"${h}\""])}}"
  # What sticks send: a WAF false positive here would drop a contest's reports and recordings.
  stick_paths = "(http.request.uri.path eq \"/api/v1/heartbeat\" or starts_with(http.request.uri.path, \"/api/v1/events\") or starts_with(http.request.uri.path, \"/api/v1/recordings\") or starts_with(http.request.uri.path, \"/api/v1/enrol\") or http.request.uri.path eq \"/api/v1/stick/session\")"
}

# Full (strict): Cloudflare checks the Origin CA certificate of the Hub. Browser Integrity Check off for the whole Hub
# name, because the Forge logs in from the desktop app.
resource "cloudflare_ruleset" "hub_config" {
  count   = local.hub_rules ? 1 : 0
  zone_id = var.cloudflare_zone_id
  name    = "hub config"
  kind    = "zone"
  phase   = "http_config_settings"

  rules = [{
    description = "Hub: strict TLS to the origin, no browser check"
    expression  = "(http.host in ${local.hub_hosts})"
    action      = "set_config"
    action_parameters = {
      ssl = "strict"
      bic = false
    }
  }]
}

resource "cloudflare_ruleset" "hub_firewall" {
  count   = local.hub_rules ? 1 : 0
  zone_id = var.cloudflare_zone_id
  name    = "hub firewall"
  kind    = "zone"
  phase   = "http_request_firewall_custom"

  rules = [{
    description = "Sticks: skip the managed WAF, the rate limit and the security level"
    expression  = "(http.host in ${local.hub_hosts} and ${local.stick_paths})"
    action      = "skip"
    action_parameters = {
      phases   = ["http_request_firewall_managed", "http_ratelimit"]
      products = ["bic", "securityLevel"]
    }
    logging = { enabled = true }
  }]
}

# The one rate-limit rule the Free plan allows: path only, counted per address and data centre over 10 s. The Hub keeps
# its own per-address limits (sign-up 10 an hour); this stops a flood before it reaches Azure.
resource "cloudflare_ruleset" "hub_rate_limit" {
  count   = local.hub_rules ? 1 : 0
  zone_id = var.cloudflare_zone_id
  name    = "hub rate limit"
  kind    = "zone"
  phase   = "http_ratelimit"

  rules = [{
    description = "Login and sign-up: 10 a 10 s per address"
    expression  = "(http.request.uri.path in {\"/api/v1/login\" \"/api/v1/register\"})"
    action      = "block"
    ratelimit = {
      characteristics     = ["ip.src", "cf.colo.id"]
      period              = 10
      requests_per_period = 10
      mitigation_timeout  = 10
    }
  }]
}

# Bot Fight Mode challenges programs and cannot be skipped per name or path on the Free plan, so it stays off for the
# whole zone.
resource "cloudflare_bot_management" "this" {
  count      = local.hub_rules ? 1 : 0
  zone_id    = var.cloudflare_zone_id
  fight_mode = false
}
