# Owner decision (2026-12-11): the Cosmos database of production and of develop scales automatically up to 4000 RU/s
# instead of refusing requests (429) past the free 1000. An environment that does not set the value keeps a manual
# 1000 RU/s, so a new one never starts billing by accident.
# This reads the environment files as text, because terraform test cannot load a var file (as in
# production_never_sleeps.tftest.hcl): block comments are cut out first, and a value set only inside a comment or one
# that is not a plain number does not count. The providers are mocked.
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

run "production_autoscales_to_4000" {
  command = plan
  variables {
    cosmos_autoscale_max_throughput = try(tonumber(regex("(?m)^cosmos_autoscale_max_throughput\\s*=\\s*(\\d+)[ \\t\\r]*(#.*)?$", replace(file("environments/production.tfvars"), "/(?s)[/][*].*?[*][/]/", ""))[0]), null)
  }
  assert {
    condition     = var.cosmos_autoscale_max_throughput == 4000
    error_message = "production.tfvars must set cosmos_autoscale_max_throughput = 4000 (owner decision 2026-12-11)."
  }
  assert {
    condition     = length(azurerm_cosmosdb_sql_database.hub.autoscale_settings) == 1 && one(azurerm_cosmosdb_sql_database.hub.autoscale_settings).max_throughput == 4000
    error_message = "With autoscale the database must carry autoscale_settings with max_throughput 4000."
  }
}

run "develop_autoscales_to_4000" {
  command = plan
  variables {
    cosmos_autoscale_max_throughput = try(tonumber(regex("(?m)^cosmos_autoscale_max_throughput\\s*=\\s*(\\d+)[ \\t\\r]*(#.*)?$", replace(file("environments/develop.tfvars"), "/(?s)[/][*].*?[*][/]/", ""))[0]), null)
  }
  assert {
    condition     = var.cosmos_autoscale_max_throughput == 4000
    error_message = "develop.tfvars must set cosmos_autoscale_max_throughput = 4000 (owner decision 2026-12-11)."
  }
  assert {
    condition     = length(azurerm_cosmosdb_sql_database.hub.autoscale_settings) == 1 && one(azurerm_cosmosdb_sql_database.hub.autoscale_settings).max_throughput == 4000
    error_message = "With autoscale the database must carry autoscale_settings with max_throughput 4000."
  }
}

run "without_the_value_the_database_stays_manual_1000" {
  command = plan
  assert {
    condition     = azurerm_cosmosdb_sql_database.hub.throughput == 1000 && length(azurerm_cosmosdb_sql_database.hub.autoscale_settings) == 0
    error_message = "With cosmos_autoscale_max_throughput unset the database must keep a manual 1000 RU/s (the free amount) and no autoscale."
  }
}
