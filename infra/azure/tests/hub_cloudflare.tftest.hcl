# The Hub behind Cloudflare: off changes nothing, on proxies the name and lets only Cloudflare reach the proxy app.
# Plans against made-up providers.
mock_provider "azurerm" {
  mock_data "azurerm_client_config" {
    defaults = {
      tenant_id = "00000000-0000-0000-0000-000000000000"
      object_id = "00000000-0000-0000-0000-000000000001"
    }
  }
  mock_data "azurerm_resource_group" {
    defaults = {
      id       = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-ckhub"
      location = "westeurope"
    }
  }
}
mock_provider "cloudflare" {}
mock_provider "random" {}
mock_provider "time" {}

variables {
  image                 = "ghcr.io/contest-keeper/ck-hub:test"
  custom_domain         = "hub-dev.example.com"
  cloudflare_zone_id    = "0123456789abcdef0123456789abcdef"
  outage_queue          = true
  ingress_serves_domain = true
}

run "off_keeps_the_name_dns_only_and_the_proxy_open" {
  command = plan
  assert {
    condition     = !cloudflare_dns_record.hub_cname[0].proxied && length(azurerm_container_app.ingress[0].ingress[0].ip_security_restriction) == 0 && length(azurerm_container_app_environment_certificate.hub_origin) == 0
    error_message = "With hub_behind_cloudflare off nothing changes: Azure's managed certificate needs the DNS-only record."
  }
  # A third trigger, even a null one, would re-run the certificate bind in every environment on the next deploy.
  assert {
    condition     = length(terraform_data.hub_certificate[0].triggers_replace) == 2
    error_message = "With the switch off the certificate bind keeps its two triggers."
  }
}

run "on_proxies_the_name_and_admits_only_cloudflare" {
  command = plan
  variables {
    hub_behind_cloudflare = true
    hub_origin_cert_pem   = "-----BEGIN CERTIFICATE-----\ncert\n-----END CERTIFICATE-----\n"
    hub_origin_key_pem    = "-----BEGIN PRIVATE KEY-----\nkey\n-----END PRIVATE KEY-----\n"
  }
  assert {
    condition     = cloudflare_dns_record.hub_cname[0].proxied
    error_message = "The Hub's record is proxied."
  }
  # Without the list anyone could skip the WAF through the Azure address and forge CF-Connecting-IP.
  assert {
    condition     = length(azurerm_container_app.ingress[0].ingress[0].ip_security_restriction) == length(var.cloudflare_ipv4_ranges) && alltrue([for r in azurerm_container_app.ingress[0].ingress[0].ip_security_restriction : r.action == "Allow"])
    error_message = "The proxy app allows Cloudflare's ranges and nothing else."
  }
  # The certificate made by hand, uploaded as one PEM (certificate, then key) and bound in place of Azure's own.
  assert {
    condition     = nonsensitive(azurerm_container_app_environment_certificate.hub_origin[0].certificate_blob_base64 == base64encode("${trimspace(var.hub_origin_cert_pem)}\n${trimspace(var.hub_origin_key_pem)}\n")) && length(terraform_data.hub_certificate[0].triggers_replace) == 3
    error_message = "The proxy app gets the Origin CA certificate from the secrets, and a new certificate re-binds."
  }
  # The deploy checks the Hub from a GitHub runner, which the Azure address now refuses.
  assert {
    condition     = output.hub_url == "https://${var.custom_domain}"
    error_message = "hub_url is the public name behind Cloudflare."
  }
}

# Without the secrets the switch must not proxy the name: the Hub would have no certificate Cloudflare accepts.
run "on_without_the_certificate_changes_nothing_and_warns" {
  command = plan
  variables {
    hub_behind_cloudflare = true
  }
  expect_failures = [check.hub_behind_cloudflare_has_what_it_needs]
  assert {
    condition     = !cloudflare_dns_record.hub_cname[0].proxied && length(azurerm_container_app.ingress[0].ingress[0].ip_security_restriction) == 0
    error_message = "With no certificate the record stays DNS only and the proxy stays open."
  }
}

run "zone_rules_never_challenge_sticks" {
  command = plan
  variables {
    zone_domain          = "example.com"
    cloudflare_hub_hosts = ["hub.example.com", "hub-dev.example.com"]
  }
  assert {
    condition     = strcontains(cloudflare_ruleset.hub_firewall[0].rules[0].expression, "/api/v1/heartbeat") && cloudflare_ruleset.hub_firewall[0].rules[0].action == "skip"
    error_message = "Stick paths skip the managed WAF and the rate limit."
  }
  # The Free plan accepts only path fields in a rate-limit rule; a host or method field fails the apply.
  assert {
    condition     = !strcontains(cloudflare_ruleset.hub_rate_limit[0].rules[0].expression, "http.host") && cloudflare_ruleset.hub_rate_limit[0].rules[0].ratelimit.period == 10
    error_message = "The rate-limit rule uses the path only and the 10 s period of the Free plan."
  }
  assert {
    condition     = cloudflare_ruleset.hub_config[0].rules[0].action_parameters.ssl == "strict" && !cloudflare_bot_management.this[0].fight_mode
    error_message = "Full (strict) to the origin, and Bot Fight Mode off: it challenges sticks and cannot be skipped on Free."
  }
}

# An empty allow-list would add no restriction, so the proxy would accept anyone.
run "an_empty_cloudflare_allow_list_is_refused" {
  command = plan
  variables {
    cloudflare_ipv4_ranges = []
  }
  expect_failures = [var.cloudflare_ipv4_ranges]
}
