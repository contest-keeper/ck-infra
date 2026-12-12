# Contest mode: develop turns it on, production leaves it off. Plans against made-up providers.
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

run "off_by_default_makes_nothing" {
  command = plan
  assert {
    condition     = length(azurerm_container_app_job.contest_scaler) == 0 && length(azurerm_key_vault_secret.contest_mode_token) == 0
    error_message = "Contest mode is off unless an environment turns it on."
  }
  assert {
    condition     = length([for e in azurerm_container_app.hub.template[0].container[0].env : e if e.name == "CK_CONTEST_MODE_TOKEN"]) == 0
    error_message = "Without contest mode the Hub has no token, so its contest-mode route stays 404."
  }
}

run "enabled_makes_a_job_with_its_own_narrow_identity" {
  command = plan
  variables {
    contest_mode_enabled = true
  }
  assert {
    condition     = azurerm_container_app_job.contest_scaler[0].schedule_trigger_config[0].cron_expression == "*/5 * * * *"
    error_message = "The job runs every 5 minutes."
  }
  assert {
    condition     = length(azurerm_role_definition.contest_scaler[0].permissions[0].actions) == 3
    error_message = "The job role has the three read and write actions and nothing else (its scope, the Hub app, is not known before apply)."
  }
  assert {
    condition     = azurerm_user_assigned_identity.contest_scaler[0].name != azurerm_user_assigned_identity.hub.name
    error_message = "The job has its own identity, not the Hub's."
  }
  assert {
    condition     = length([for s in azurerm_container_app_job.contest_scaler[0].secret : s if s.value == null]) == 1
    error_message = "The job's token is a Key Vault reference, not a value."
  }
}

run "up_size_must_be_twice_the_cpu" {
  command = plan
  variables {
    contest_hub_cpu    = 1
    contest_hub_memory = "1Gi"
  }
  expect_failures = [var.contest_hub_memory]
}
