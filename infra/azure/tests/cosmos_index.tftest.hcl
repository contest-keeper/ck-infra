# Offline test of the Cosmos indexing policy: the providers are mocked.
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

run "only_queried_paths_are_indexed" {
  command = plan
  assert {
    condition     = one(azurerm_cosmosdb_sql_container.hub.indexing_policy).indexing_mode == "consistent" && contains([for p in one(azurerm_cosmosdb_sql_container.hub.indexing_policy).excluded_path : p.path], "/*")
    error_message = "Everything not listed must be excluded from the index."
  }
  assert {
    condition     = alltrue([for need in ["/pk/?", "/kind/?", "/ord/?", "/received_us/?", "/stored_us/?", "/event/kind/?"] : contains([for p in one(azurerm_cosmosdb_sql_container.hub.indexing_policy).included_path : p.path], need)])
    error_message = "The partition key, kind, the sort fields, the stored time and the nested event kind must stay indexed."
  }

  assert {
    condition     = !contains([for p in one(azurerm_cosmosdb_sql_container.hub.indexing_policy).included_path : p.path], "/id/?")
    error_message = "Cosmos refuses a policy that names the system property id."
  }
}
