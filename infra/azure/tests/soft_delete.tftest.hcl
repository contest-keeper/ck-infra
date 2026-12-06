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

run "deleted_blobs_and_containers_can_be_restored" {
  command = plan

  # Recordings are the evidence of a contest: an accidental delete must not be final.
  assert {
    condition     = azurerm_storage_account.downloads.blob_properties[0].delete_retention_policy[0].days >= 14 && azurerm_storage_account.downloads.blob_properties[0].container_delete_retention_policy[0].days >= 14
    error_message = "The storage account must keep deleted blobs and containers for at least two weeks."
  }
}
