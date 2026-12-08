# Offline tests of how long the infrastructure keeps contestants' data: the providers are mocked, so no Azure call is
# made. The figures are the ones the privacy notice and the records of processing state (docs/azure.md, "How long
# the infrastructure keeps data"): change one, change those texts.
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

# An organiser may keep recordings up to 365 days. A storage rule that deletes sooner removes recordings the Hub still
# lists. Production sets no rule at all (0), or one at least a year long. This reads production.tfvars as text
# (terraform test cannot load a var file); a block comment anywhere in the file fails the test (it cannot be read reliably as text), and only a plain number on its own line counts.
run "production_storage_never_deletes_recordings_before_the_longest_retention" {
  command = plan
  variables {
    recordings_max_age_days = can(regex("[/][*]", file("environments/production.tfvars"))) ? 1 : can(regex("(?m)^recordings_max_age_days", file("environments/production.tfvars"))) ? tonumber(regex("(?m)^recordings_max_age_days\\s*=\\s*(\\d+)[ \\t\\r]*(#.*)?$", file("environments/production.tfvars"))[0]) : 0
  }
  assert {
    condition     = var.recordings_max_age_days == 0 || var.recordings_max_age_days >= 365
    error_message = "production.tfvars: recordings_max_age_days must be unset or at least 365 (and the file must hold no block comment), or storage deletes recordings the Hub still keeps (an organiser may keep them 365 days)."
  }
}

# The Hub's console log and the Key Vault audit log go to this workspace. It must not keep them longer than the
# privacy notice says.
run "the_log_workspace_keeps_30_days" {
  command = plan
  assert {
    condition     = azurerm_log_analytics_workspace.this[0].retention_in_days == 30
    error_message = "Log Analytics keeps logs 30 days: the privacy notice and docs/azure.md say so. Change the texts together with this."
  }
}
