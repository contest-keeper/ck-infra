# Decision D6 (2026-12-08): production never sleeps. The Hub and the proxy stay at one replica, always on, and
# the 11-13 USD a month that costs is accepted (monthly_budget = 15). A replica that has to wake can miss the 5 s a
# stick waits, so what the stick sent is lost, and a Hub that sleeps resets lockouts and pairings.
# This reads environments/production.tfvars as text, because terraform test cannot load a var file. Block comments
# are cut out first (line comments never match the anchored pattern). It fails when either value is set below 1, is
# no longer set there, is only set inside a comment, or is not a plain number (for example `1 - 1`).
mock_provider "azurerm" {
  mock_data "azurerm_client_config" {
    defaults = {
      tenant_id       = "00000000-0000-0000-0000-000000000001"
      subscription_id = "00000000-0000-0000-0000-000000000002"
      object_id       = "00000000-0000-0000-0000-000000000003"
    }
  }
  mock_data "azurerm_resource_group" {
    defaults = {
      id       = "/subscriptions/00000000-0000-0000-0000-000000000002/resourceGroups/rg-ckhub"
      location = "germanywestcentral"
    }
  }
}
mock_provider "cloudflare" {}
mock_provider "random" {}
mock_provider "time" {}

variables {
  image = "ghcr.io/contest-keeper/ck-hub:0.1.0"
}

run "production_hub_and_proxy_never_sleep" {
  command = plan
  variables {
    min_replicas         = tonumber(regex("(?m)^min_replicas\\s*=\\s*(\\d+)[ \\t\\r]*(#.*)?$", replace(file("environments/production.tfvars"), "/(?s)[/][*].*?[*][/]/", ""))[0])
    ingress_min_replicas = tonumber(regex("(?m)^ingress_min_replicas\\s*=\\s*(\\d+)[ \\t\\r]*(#.*)?$", replace(file("environments/production.tfvars"), "/(?s)[/][*].*?[*][/]/", ""))[0])
  }
  assert {
    condition     = var.min_replicas >= 1
    error_message = "D6: production.tfvars must keep min_replicas at 1. Production never sleeps, so nobody lowers it to save money."
  }
  assert {
    condition     = var.ingress_min_replicas >= 1
    error_message = "D6: production.tfvars must keep ingress_min_replicas at 1. Production never sleeps, so nobody lowers it to save money."
  }
}
