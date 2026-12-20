# The Hub behind Cloudflare (hub_behind_cloudflare, from the GitHub environment variable HUB_BEHIND_CLOUDFLARE): the
# record is proxied, so floods meet Cloudflare's DDoS protection, WAF and rate limit (zone.tf) before they cost money.
# Needs the ck-hub version that takes the client address from CF-Connecting-IP and keeps every wait under Cloudflare's
# 100 s; with an older Hub every per-address limit counts a whole Cloudflare data centre as one client.
#
# Certificate: a Cloudflare Origin CA certificate, valid 15 years, so nothing renews and no person is needed. Azure's
# free managed certificate cannot be used: Microsoft requires its CNAME to point straight at the app ("Cloudflare"
# is named as blocking issuance and renewal) and the app to be reachable from DigiCert, which the IP list below
# forbids. The Origin CA certificate is trusted only by Cloudflare: turning this off binds a managed one again
# (terraform_data.hub_certificate), so do that in a deploy, never by greying the cloud in the dashboard.
# Its private key is in the Terraform state, like the environment's other secrets; a Key Vault copy would add an
# identity for the environment and protect nothing the state does not already hold.

locals {
  hub_cf = var.hub_behind_cloudflare && local.manage_dns && var.ingress_serves_domain && var.outage_queue
}

resource "tls_private_key" "hub_origin" {
  count     = local.hub_cf ? 1 : 0
  algorithm = "RSA"
  rsa_bits  = 2048
}

resource "tls_cert_request" "hub_origin" {
  count           = local.hub_cf ? 1 : 0
  private_key_pem = tls_private_key.hub_origin[0].private_key_pem
  dns_names       = [var.custom_domain]

  subject {
    common_name = var.custom_domain
  }
}

resource "cloudflare_origin_ca_certificate" "hub" {
  count              = local.hub_cf ? 1 : 0
  csr                = tls_cert_request.hub_origin[0].cert_request_pem
  hostnames          = [var.custom_domain]
  request_type       = "origin-rsa"
  requested_validity = 5475
}

resource "azurerm_container_app_environment_certificate" "hub_origin" {
  count                        = local.hub_cf ? 1 : 0
  name                         = "cf-origin-${replace(var.custom_domain, ".", "-")}"
  container_app_environment_id = local.own_environment ? azurerm_container_app_environment.this[0].id : data.azurerm_container_app_environment.shared[0].id
  certificate_blob_base64      = base64encode("${cloudflare_origin_ca_certificate.hub[0].certificate}\n${tls_private_key.hub_origin[0].private_key_pem}")
  # PEM with an unencrypted key: the provider wants a password argument, and Azure takes an empty one.
  certificate_password = ""
  tags                 = var.tags
}

# A switch that silently does nothing would leave the Hub exposed while the owner thinks it is behind Cloudflare.
check "hub_behind_cloudflare_has_what_it_needs" {
  assert {
    condition     = !var.hub_behind_cloudflare || local.hub_cf
    error_message = "hub_behind_cloudflare is on but changes nothing: it needs custom_domain, cloudflare_zone_id, outage_queue and ingress_serves_domain."
  }
}
