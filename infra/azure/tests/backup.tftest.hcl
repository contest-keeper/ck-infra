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

variables {
  image = "ghcr.io/contest-keeper/ck-hub:test"
}

run "the_database_is_backed_up_continuously" {
  command = plan

  # The daily copy could lose a day of contest data.
  assert {
    condition     = one(azurerm_cosmosdb_account.this.backup).type == "Continuous" && one(azurerm_cosmosdb_account.this.backup).tier == "Continuous7Days"
    error_message = "The database must use continuous backup with 7 days of history."
  }
}
