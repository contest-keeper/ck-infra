# Offline tests of the recordings retention rule: the providers are mocked, so no Azure call is made.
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

run "no_rule_by_default" {
  command = plan
  assert {
    condition     = length(azurerm_storage_management_policy.recordings) == 0
    error_message = "The rule is opt-in: its age must be above the Hub's longest retention."
  }
}

run "the_rule_covers_only_the_recordings_container" {
  command = plan
  variables {
    recordings_max_age_days = 90
  }
  assert {
    condition     = one(azurerm_storage_management_policy.recordings[0].rule).filters[0].prefix_match == toset(["recordings/"])
    error_message = "The rule must not reach the installers or the status history."
  }
  assert {
    condition     = one(one(azurerm_storage_management_policy.recordings[0].rule).actions[0].base_blob).delete_after_days_since_modification_greater_than == 90
    error_message = "The age must be the configured number of days."
  }
}

run "a_fraction_of_a_day_is_refused" {
  command = plan
  variables {
    recordings_max_age_days = 1.5
  }
  expect_failures = [var.recordings_max_age_days]
}

run "a_negative_age_is_refused" {
  command = plan
  variables {
    recordings_max_age_days = -3
  }
  expect_failures = [var.recordings_max_age_days]
}

run "downloads_rule_covers_only_the_downloads_container" {
  command = plan
  variables {
    downloads_max_age_days = 7
  }
  assert {
    condition     = one(azurerm_storage_management_policy.recordings[0].rule).filters[0].prefix_match == toset(["downloads/"])
    error_message = "The downloads rule must cover only the downloads container."
  }
  assert {
    condition     = one(one(azurerm_storage_management_policy.recordings[0].rule).actions[0].base_blob).delete_after_days_since_modification_greater_than == 7
    error_message = "The age must be the configured number of days."
  }
}

run "a_negative_downloads_age_is_refused" {
  command = plan
  variables {
    downloads_max_age_days = -1
  }
  expect_failures = [var.downloads_max_age_days]
}
