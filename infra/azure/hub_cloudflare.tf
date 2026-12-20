# The Hub behind Cloudflare (hub_behind_cloudflare, from the GitHub environment variable HUB_BEHIND_CLOUDFLARE): the
# record is proxied, so floods meet Cloudflare's DDoS protection, WAF and rate limit (zone.tf) before they cost money.
# Needs the ck-hub version that takes the client address from CF-Connecting-IP and keeps every wait under Cloudflare's
# 100 s; with an older Hub every per-address limit counts a whole Cloudflare data centre as one client.
#
# Certificate: a Cloudflare Origin CA certificate, valid 15 years, made once by hand in the dashboard and passed in as
# the environment secrets HUB_ORIGIN_CERT_PEM and HUB_ORIGIN_KEY_PEM (docs/azure.md). Made by hand so no Cloudflare
# token needs SSL and Certificates Edit, which would let the develop token change the zone's SSL for production too.
# Azure's free managed certificate cannot be used: Microsoft requires its CNAME to point straight at the app
# ("Cloudflare" is named as blocking issuance and renewal) and the app to be reachable from DigiCert, which the IP list
# forbids. Only Cloudflare trusts the Origin CA certificate: turning this off binds a managed one again
# (terraform_data.hub_certificate), so do that in a deploy, never by greying the cloud in the dashboard.

locals {
  # Whether the secrets are set is not secret, and count refuses sensitive values.
  hub_cf = (var.hub_behind_cloudflare && local.manage_dns && var.ingress_serves_domain && var.outage_queue
  && nonsensitive(var.hub_origin_cert_pem != "" && var.hub_origin_key_pem != ""))
}

resource "azurerm_container_app_environment_certificate" "hub_origin" {
  count                        = local.hub_cf ? 1 : 0
  name                         = "cf-origin-${replace(var.custom_domain, ".", "-")}"
  container_app_environment_id = local.own_environment ? azurerm_container_app_environment.this[0].id : data.azurerm_container_app_environment.shared[0].id
  certificate_blob_base64      = base64encode("${trimspace(var.hub_origin_cert_pem)}\n${trimspace(var.hub_origin_key_pem)}\n")
  # PEM with an unencrypted key: the provider wants a password argument, and Azure takes an empty one.
  certificate_password = ""
  tags                 = var.tags
}

# A switch that silently does nothing would leave the Hub exposed while the owner thinks it is behind Cloudflare.
check "hub_behind_cloudflare_has_what_it_needs" {
  assert {
    condition     = !var.hub_behind_cloudflare || local.hub_cf
    error_message = "hub_behind_cloudflare is on but changes nothing: it needs custom_domain, cloudflare_zone_id, outage_queue, ingress_serves_domain and the secrets HUB_ORIGIN_CERT_PEM and HUB_ORIGIN_KEY_PEM."
  }
}
