# Contest mode: the Hub runs bigger only around contests. A job runs the Hub's own image as `ck-hub contest-size`
# every few minutes. It reads the contests from the database (read-only), asks the judges for the times of contests
# not over, and sets the Hub's size through the Azure API only when it differs. On any error it keeps the size. It
# replaces the shell script and the Azure CLI image, and no longer calls the Hub, so it does not keep the Hub awake.
# Develop only for now.
#
# The job changes cpu, memory and min replicas, so main.tf tells Terraform to leave those three alone. A size
# change is a new revision: a restart and a history reload for every stick. That is why the job changes the size
# only when it differs.

locals {
  contest_mode = var.contest_mode_enabled
}

# Its own identity: a compromised Hub cannot resize itself, and the job can read the database but not write it.
resource "azurerm_user_assigned_identity" "contest_scaler" {
  count               = local.contest_mode ? 1 : 0
  name                = local.names.scaler_identity
  resource_group_name = data.azurerm_resource_group.this.name
  location            = data.azurerm_resource_group.this.location
  tags                = var.tags
}

# Read the data only (built-in "Cosmos DB Built-in Data Reader"): the job never writes the database.
resource "azurerm_cosmosdb_sql_role_assignment" "scaler_read" {
  count = local.contest_mode ? 1 : 0

  resource_group_name = data.azurerm_resource_group.this.name
  account_name        = azurerm_cosmosdb_account.this.name
  role_definition_id  = "${azurerm_cosmosdb_account.this.id}/sqlRoleDefinitions/00000000-0000-0000-0000-000000000001"
  principal_id        = azurerm_user_assigned_identity.contest_scaler[0].principal_id
  scope               = azurerm_cosmosdb_account.this.id
}

# Container Apps Contributor is the narrowest built-in role that updates an app, and it is given on the Hub app alone,
# not the resource group. (A custom role would need rights the deploy identity does not have.)
resource "azurerm_role_assignment" "scaler_hub_app" {
  count = local.contest_mode ? 1 : 0

  scope                = azurerm_container_app.hub.id
  role_definition_name = "Container Apps Contributor"
  principal_id         = azurerm_user_assigned_identity.contest_scaler[0].principal_id
}

# Writing the app sends its identity list along, which Azure allows only to a caller who may assign that identity.
resource "azurerm_role_assignment" "scaler_hub_identity" {
  count = local.contest_mode ? 1 : 0

  scope                = azurerm_user_assigned_identity.hub.id
  role_definition_name = "Managed Identity Operator"
  principal_id         = azurerm_user_assigned_identity.contest_scaler[0].principal_id
}

resource "time_sleep" "scaler_roles" {
  count           = local.contest_mode ? 1 : 0
  create_duration = "60s"
  triggers = {
    roles = join(",", [
      azurerm_cosmosdb_sql_role_assignment.scaler_read[0].id,
      azurerm_role_assignment.scaler_hub_app[0].id,
      azurerm_role_assignment.scaler_hub_identity[0].id,
    ])
  }
}

resource "azurerm_container_app_job" "contest_scaler" {
  count = local.contest_mode ? 1 : 0

  name                         = local.names.scaler_job
  resource_group_name          = data.azurerm_resource_group.this.name
  location                     = data.azurerm_resource_group.this.location
  container_app_environment_id = local.own_environment ? azurerm_container_app_environment.this[0].id : data.azurerm_container_app_environment.shared[0].id
  tags                         = var.tags

  replica_timeout_in_seconds = 300
  replica_retry_limit        = 0

  schedule_trigger_config {
    cron_expression          = var.contest_poll_cron
    parallelism              = 1
    replica_completion_count = 1
  }

  identity {
    type         = "UserAssigned"
    identity_ids = [azurerm_user_assigned_identity.contest_scaler[0].id]
  }

  dynamic "secret" {
    for_each = var.registry_password != "" ? [1] : []

    content {
      name  = "registry-password"
      value = var.registry_password
    }
  }

  dynamic "registry" {
    for_each = var.registry_password != "" ? [1] : []

    content {
      server               = "ghcr.io"
      username             = "contest-keeper"
      password_secret_name = "registry-password"
    }
  }

  template {
    container {
      name   = "scaler"
      image  = var.image
      args   = ["contest-size"]
      cpu    = 0.25
      memory = "0.5Gi"

      env {
        name  = "CK_COSMOS_ENDPOINT"
        value = azurerm_cosmosdb_account.this.endpoint
      }
      env {
        name  = "CK_COSMOS_REGION"
        value = azurerm_cosmosdb_account.this.location
      }
      # Signs in to the database and to the Azure API.
      env {
        name  = "AZURE_CLIENT_ID"
        value = azurerm_user_assigned_identity.contest_scaler[0].client_id
      }
      env {
        name  = "CK_HUB_APP_ID"
        value = azurerm_container_app.hub.id
      }
      env {
        name  = "CK_LEAD_MINUTES"
        value = tostring(var.contest_lead_minutes)
      }
      env {
        name  = "CK_GRACE_MINUTES"
        value = tostring(var.contest_grace_minutes)
      }
      env {
        name  = "CK_UP_CPU"
        value = tostring(var.contest_hub_cpu)
      }
      env {
        name  = "CK_UP_MEMORY"
        value = var.contest_hub_memory
      }
      env {
        name  = "CK_UP_MIN_REPLICAS"
        value = "1"
      }
      env {
        name  = "CK_DOWN_CPU"
        value = tostring(var.hub_cpu)
      }
      env {
        name  = "CK_DOWN_MEMORY"
        value = var.hub_memory
      }
      env {
        name  = "CK_DOWN_MIN_REPLICAS"
        value = tostring(var.min_replicas)
      }
    }
  }

  depends_on = [time_sleep.scaler_roles]
}
