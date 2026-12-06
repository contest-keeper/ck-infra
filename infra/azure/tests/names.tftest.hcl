# Resource names, planned against made-up providers: nothing here reaches Azure or Cloudflare.

mock_provider "azurerm" {
  mock_data "azurerm_client_config" {
    defaults = {
      tenant_id       = "00000000-0000-0000-0000-000000000000"
      subscription_id = "00000000-0000-0000-0000-000000000002"
      object_id       = "00000000-0000-0000-0000-000000000001"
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

override_resource {
  target = azurerm_email_communication_service_domain.mail
  values = {
    id = "/subscriptions/00000000-0000-0000-0000-000000000002/resourceGroups/rg-ckhub/providers/Microsoft.Communication/emailServices/ecs/domains/mail.example.test"
    verification_records = [{
      domain = [{ name = "@", type = "TXT", value = "ms-domain-verification=x", ttl = 3600 }]
      spf    = [{ name = "@", type = "TXT", value = "v=spf1 include:spf.protection.outlook.com -all", ttl = 3600 }]
      dkim   = [{ name = "selector1-azurecomm-prod-net._domainkey", type = "CNAME", value = "a.example.net", ttl = 3600 }]
      dkim2  = [{ name = "selector2-azurecomm-prod-net._domainkey", type = "CNAME", value = "b.example.net", ttl = 3600 }]
    }]
  }
}

variables {
  image              = "ghcr.io/contest-keeper/ck-hub:test"
  config_signing_key = "a-test-seed-that-is-not-a-real-key"
  outage_queue       = true
  custom_domain      = "hub.example.test"
  mail_domain        = "mail.example.test"
  cloudflare_zone_id = "0123456789abcdef0123456789abcdef"
}

# Microsoft's naming convention (Cloud Adoption Framework): <type>-<workload>-<environment>-<instance>.
run "new_environments_get_the_standard_names" {
  command = plan

  variables {
    environment = "prod"
  }

  assert {
    condition = alltrue([
      azurerm_key_vault.this.name == "kv-ckhub-prod-001",
      azurerm_storage_account.downloads.name == "stckhubprod001",
      azurerm_container_app.hub.name == "ca-ckhub-hub-prod-001",
      azurerm_container_app.ingress[0].name == "ca-ckhub-ingress-prod-001",
      azurerm_servicebus_namespace.this[0].name == "sbns-ckhub-prod-001",
      azurerm_communication_service.mail[0].name == "acs-ckhub-prod-001",
      azurerm_cosmosdb_account.this.name == "cosmos-ckhub-prod-001",
      azurerm_log_analytics_workspace.this[0].name == "log-ckhub-prod-001",
      azurerm_container_app_environment.this[0].name == "cae-ckhub-prod-001",
    ])
    error_message = "A new environment's resources follow <type>-<workload>-<environment>-<instance>, with Microsoft's abbreviations."
  }
}

# Azure cannot rename these: a different name deletes the resource and its data. These are the names that exist today
# (suffix i2s17 is dev's), so an edit that moves them fails here instead of in a deploy.
run "legacy_names_stay_what_they_are" {
  command = plan

  variables {
    legacy_names = true
  }

  # The suffix dev has today; override_during plan, or the suffix is unknown while planning.
  override_resource {
    target          = random_string.suffix
    override_during = plan
    values          = { result = "i2s17" }
  }

  assert {
    condition = alltrue([
      azurerm_key_vault.this.name == "kv-ckhub-i2s17",
      azurerm_storage_account.downloads.name == "ckhubdli2s17",
      azurerm_container_app.hub.name == "ca-ckhub-i2s17",
      azurerm_container_app.ingress[0].name == "ca-ckhub-i2s17-in",
      azurerm_servicebus_namespace.this[0].name == "sb-ckhub-i2s17",
      azurerm_communication_service.mail[0].name == "cs-ckhub-i2s17",
      azurerm_cosmosdb_account.this.name == "cosmos-ckhub-i2s17",
      azurerm_log_analytics_workspace.this[0].name == "log-ckhub-i2s17",
      azurerm_container_app_environment.this[0].name == "cae-ckhub-i2s17",
      azurerm_user_assigned_identity.hub.name == "id-ckhub-i2s17",
      azurerm_user_assigned_identity.ingress[0].name == "id-ckhub-i2s17-ingress",
    ])
    error_message = "An existing environment keeps the names it has: a rename deletes the resource and its data."
  }
}

run "an_unknown_environment_is_refused" {
  command = plan

  variables {
    environment = "production"
  }

  expect_failures = [var.environment]
}
