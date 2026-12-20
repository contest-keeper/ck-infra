# Audit logs: production keeps who wrote or deleted data, develop saves the ingestion. Plans against made-up providers.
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
  outage_queue       = true
  custom_domain      = "hub.example.com"
  mail_domain        = "mail.example.com"
  cloudflare_zone_id = "0123456789abcdef0123456789abcdef"
}

run "off_by_default" {
  command = plan
  assert {
    condition     = length(azurerm_monitor_diagnostic_setting.audit) == 0
    error_message = "Audit logs are off unless an environment turns them on (develop pays for every GB)."
  }
}

# Reads are left out on purpose: a read log line per heartbeat would fill the daily cap the Hub's logs share.
run "on_logs_writes_and_deletes_of_every_data_store_but_no_reads" {
  command = plan
  variables {
    audit_logs = tobool(regex("(?m)^audit_logs\\s*=\\s*(true|false)", file("environments/production.tfvars"))[0])
  }
  assert {
    condition     = toset(keys(azurerm_monitor_diagnostic_setting.audit)) == toset(["cosmos", "storage", "service_bus", "mail"])
    error_message = "production.tfvars must turn audit_logs on, for Cosmos, storage, Service Bus and mail."
  }
  assert {
    condition     = length(setintersection(flatten([for s in azurerm_monitor_diagnostic_setting.audit : [for l in s.enabled_log : l.category]]), ["StorageRead", "DataPlaneRequests"])) == 0
    error_message = "No per-read category: they would fill the daily log cap."
  }
}
