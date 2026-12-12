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

# Develop keeps every replaced image and installer for the soft delete period, which is what its storage bill is
# made of. It sets 1 day there; production, which sets nothing, keeps the two weeks above.
run "the_soft_delete_days_are_used_for_blobs_and_containers" {
  command = plan
  variables {
    soft_delete_days = 1
  }
  assert {
    condition     = azurerm_storage_account.downloads.blob_properties[0].delete_retention_policy[0].days == 1 && azurerm_storage_account.downloads.blob_properties[0].container_delete_retention_policy[0].days == 1
    error_message = "soft_delete_days must set both the blob and the container retention."
  }
}

run "develop_keeps_deleted_blobs_one_day" {
  command = plan
  variables {
    soft_delete_days = tonumber(regex("(?m)^soft_delete_days\\s*=\\s*(\\d+)[ \\t\\r]*(#.*)?$", file("environments/develop.tfvars"))[0])
  }
  assert {
    condition     = var.soft_delete_days == 1
    error_message = "develop.tfvars must set soft_delete_days = 1: develop pays for every deleted installer and image until the soft delete ends."
  }
}

run "production_does_not_shorten_the_soft_delete" {
  command = plan
  # Unset in production.tfvars means the 14-day default.
  variables {
    soft_delete_days = can(regex("(?m)^soft_delete_days", file("environments/production.tfvars"))) ? tonumber(regex("(?m)^soft_delete_days\\s*=\\s*(\\d+)[ \\t\\r]*(#.*)?$", file("environments/production.tfvars"))[0]) : 14
  }
  assert {
    condition     = var.soft_delete_days >= 14
    error_message = "Production keeps at least 14 days of soft delete: recordings are evidence and must stay recoverable."
  }
}

run "a_soft_delete_of_zero_days_is_refused" {
  command = plan
  variables {
    soft_delete_days = 0
  }
  expect_failures = [var.soft_delete_days]
}
