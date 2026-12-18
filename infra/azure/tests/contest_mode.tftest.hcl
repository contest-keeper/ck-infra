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
    condition     = length(azurerm_container_app_job.contest_scaler) == 0 && length(azurerm_cosmosdb_sql_role_assignment.scaler_read) == 0
    error_message = "Contest mode is off unless an environment turns it on."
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
    condition     = azurerm_role_assignment.scaler_hub_app[0].role_definition_name == "Container Apps Contributor"
    error_message = "The job gets the narrow built-in role on the Hub app."
  }
  assert {
    condition     = azurerm_user_assigned_identity.contest_scaler[0].name != azurerm_user_assigned_identity.hub.name
    error_message = "The job has its own identity, not the Hub's."
  }
  assert {
    condition     = azurerm_container_app_job.contest_scaler[0].template[0].container[0].image == var.image && azurerm_container_app_job.contest_scaler[0].template[0].container[0].args[0] == "contest-size"
    error_message = "The job runs the Hub's own image as ck-hub contest-size, not an Azure CLI image."
  }
}

run "enabled_scaler_reads_cosmos_with_the_built_in_data_reader_role" {
  command = plan
  override_resource {
    target          = azurerm_cosmosdb_account.this
    override_during = plan
    values = {
      id = "/subscriptions/00000000-0000-0000-0000-000000000002/resourceGroups/rg-ckhub/providers/Microsoft.DocumentDB/databaseAccounts/ckhub"
    }
  }
  variables {
    contest_mode_enabled = true
  }
  assert {
    condition     = endswith(azurerm_cosmosdb_sql_role_assignment.scaler_read[0].role_definition_id, "/sqlRoleDefinitions/00000000-0000-0000-0000-000000000001")
    error_message = "The job gets the Cosmos built-in Data Reader role (read-only), never the Data Contributor role."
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
