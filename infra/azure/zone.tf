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

  rules = [{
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
  }]
}
