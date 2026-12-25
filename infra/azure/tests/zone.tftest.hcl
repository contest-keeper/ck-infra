# The zone-wide records: one environment owns them, and the CAA list keeps every CA that issues for the domain today.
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
  image              = "ghcr.io/contest-keeper/ck-hub:test"
  cloudflare_zone_id = "0123456789abcdef0123456789abcdef"
}

# Develop shares the zone: if it also made these, the two states would overwrite each other (and two _dmarc records
# void DMARC for the whole domain).
run "only_production_owns_the_zone" {
  command = plan
  # Any mention, whatever its syntax: the zone_domain default (empty) is what keeps develop out of the zone.
  assert {
    condition     = !can(regex("(?m)^\\s*zone_domain", file("environments/develop.tfvars"))) && length(cloudflare_dns_record.zone_dmarc) == 0 && length(cloudflare_zone_dnssec.this) == 0 && length(cloudflare_ruleset.redirects) == 0
    error_message = "develop.tfvars must not set zone_domain: production owns the zone-wide records."
  }
}

run "production_owns_the_zone" {
  command = plan
  variables {
    zone_domain               = regex("(?m)^zone_domain\\s*=\\s*\"([^\"]*)\"", file("environments/production.tfvars"))[0]
    mail_dmarc_report_address = "reports@example.net"
  }
  assert {
    condition     = cloudflare_zone_dnssec.this[0].status == "active"
    error_message = "DNSSEC must be on."
  }
  assert {
    condition     = contains([for t in split(";", cloudflare_dns_record.zone_dmarc[0].content) : trimspace(t)], "p=reject") && strcontains(cloudflare_dns_record.zone_dmarc[0].content, "rua=mailto:reports@example.net")
    error_message = "The apex DMARC rejects forged mail and asks for reports."
  }
  # A CA missing here can no longer renew: DigiCert for the Azure managed Hub certificates, the rest for Cloudflare's.
  assert {
    condition     = length(setsubtract(["digicert.com", "letsencrypt.org", "pki.goog; cansignhttpexchanges=yes", "ssl.com"], [for r in cloudflare_dns_record.caa : r.data.value])) == 0
    error_message = "CAA must allow DigiCert (Azure) and Let's Encrypt, Google Trust Services and SSL.com (Cloudflare Universal SSL)."
  }
}

# http://dev.contestkeeper.com/ answered 200 from the cache although Always Use HTTPS was on: the redirect rule must
# name every website host, keep path and query, and sit next to (not replace) the www rule.
run "website_http_is_redirected_to_https" {
  command = plan
  variables {
    zone_domain              = "example.org"
    cloudflare_website_hosts = ["example.org", "dev.example.org"]
  }
  assert {
    condition     = length(cloudflare_ruleset.redirects[0].rules) == 2 && cloudflare_ruleset.redirects[0].rules[0].description == "www to the apex"
    error_message = "The www rule stays and the https rule is added."
  }
  assert {
    condition     = cloudflare_ruleset.redirects[0].rules[1].expression == "(not ssl and http.host in {\"example.org\" \"dev.example.org\"})" && cloudflare_ruleset.redirects[0].rules[1].action_parameters.from_value.status_code == 301 && cloudflare_ruleset.redirects[0].rules[1].action_parameters.from_value.preserve_query_string
    error_message = "Plain HTTP to every website host gets a 301 to HTTPS with the query kept."
  }
}

run "no_website_hosts_no_https_rule" {
  command = plan
  variables {
    zone_domain = "example.org"
  }
  assert {
    condition     = length(cloudflare_ruleset.redirects[0].rules) == 1
    error_message = "Without website hosts only the www rule exists."
  }
}

# A path missing here goes through the managed WAF, where a false positive drops what a stick sends.
run "every_stick_path_skips_the_waf" {
  command = plan
  variables {
    zone_domain          = "example.org"
    cloudflare_hub_hosts = ["hub.example.org"]
  }
  assert {
    condition = alltrue([
      for path in ["heartbeat", "events", "recordings", "enrol", "stick/session"] :
      strcontains(cloudflare_ruleset.hub_firewall[0].rules[0].expression, "\"/api/v1/${path}\"")
    ])
    error_message = "Every path a stick sends to must skip the managed WAF."
  }
}
