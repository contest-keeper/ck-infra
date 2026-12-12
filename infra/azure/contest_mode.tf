# Contest mode: the Hub runs bigger only around contests. A job asks the Hub every few minutes whether a contest
# window (in any organization) is near or running, and sets the Hub's size. The Hub is the one that knows the
# windows (they come from the judges), so the job reads them from /api/v1/contest-mode. Develop only for now.
#
# The job changes cpu, memory and min replicas, so main.tf tells Terraform to leave those three alone. A size
# change is a new revision: a restart and a history reload for every stick. That is why the job changes the size
# only when it differs.

locals {
  contest_mode = var.contest_mode_enabled
}

# The bearer secret the Hub checks and the job sends. Made fresh and never stored in the state.
ephemeral "random_password" "contest_mode" {
  count = local.contest_mode ? 1 : 0

  length  = 48
  special = false
}

resource "azurerm_key_vault_secret" "contest_mode_token" {
  count = local.contest_mode ? 1 : 0

  name             = "contest-mode-token"
  key_vault_id     = azurerm_key_vault.this.id
  value_wo         = ephemeral.random_password.contest_mode[0].result
  value_wo_version = 1
  tags             = var.tags

  depends_on = [time_sleep.vault_writer]
}

# Its own identity: a compromised Hub cannot resize itself, and the job cannot read the Hub's other secrets.
resource "azurerm_user_assigned_identity" "contest_scaler" {
  count               = local.contest_mode ? 1 : 0
  name                = local.names.scaler_identity
  resource_group_name = data.azurerm_resource_group.this.name
  location            = data.azurerm_resource_group.this.location
  tags                = var.tags
}

resource "azurerm_role_assignment" "hub_contest_mode_token" {
  count = local.contest_mode ? 1 : 0

  scope                = azurerm_key_vault_secret.contest_mode_token[0].resource_versionless_id
  role_definition_name = "Key Vault Secrets User"
  principal_id         = azurerm_user_assigned_identity.hub.principal_id
}

resource "azurerm_role_assignment" "scaler_contest_mode_token" {
  count = local.contest_mode ? 1 : 0

  scope                = azurerm_key_vault_secret.contest_mode_token[0].resource_versionless_id
  role_definition_name = "Key Vault Secrets User"
  principal_id         = azurerm_user_assigned_identity.contest_scaler[0].principal_id
}

# No built-in role reads and updates one container app and nothing else (Contributor is too wide even on the app: it
# also lists secrets and deletes). So a custom role, assignable on the Hub app only.
resource "azurerm_role_definition" "contest_scaler" {
  count = local.contest_mode ? 1 : 0

  name        = "${local.base}-contest-scaler"
  scope       = azurerm_container_app.hub.id
  description = "Reads the Hub container app and changes its size. Nothing else."

  permissions {
    actions = [
      "Microsoft.App/containerApps/read",
      "Microsoft.App/containerApps/write",
      "Microsoft.App/containerApps/revisions/read",
    ]
  }

  assignable_scopes = [azurerm_container_app.hub.id]
}

resource "azurerm_role_assignment" "scaler_hub_app" {
  count = local.contest_mode ? 1 : 0

  scope              = azurerm_container_app.hub.id
  role_definition_id = azurerm_role_definition.contest_scaler[0].role_definition_resource_id
  principal_id       = azurerm_user_assigned_identity.contest_scaler[0].principal_id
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
      azurerm_role_assignment.scaler_contest_mode_token[0].id,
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

  secret {
    name                = "contest-mode-token"
    key_vault_secret_id = azurerm_key_vault_secret.contest_mode_token[0].versionless_id
    identity            = azurerm_user_assigned_identity.contest_scaler[0].id
  }

  template {
    container {
      name    = "scaler"
      image   = var.contest_scaler_image
      cpu     = 0.25
      memory  = "0.5Gi"
      command = ["/bin/bash", "-c"]
      args    = [file("${path.module}/scripts/contest-scaler.sh")]

      env {
        name        = "CK_CONTEST_MODE_TOKEN"
        secret_name = "contest-mode-token"
      }
      env {
        name  = "AZURE_CLIENT_ID"
        value = azurerm_user_assigned_identity.contest_scaler[0].client_id
      }
      env {
        name  = "RESOURCE_GROUP"
        value = data.azurerm_resource_group.this.name
      }
      env {
        name  = "HUB_APP"
        value = azurerm_container_app.hub.name
      }
      env {
        name  = "HUB_FQDN"
        value = azurerm_container_app.hub.ingress[0].fqdn
      }
      env {
        name  = "LEAD_MINUTES"
        value = tostring(var.contest_lead_minutes)
      }
      env {
        name  = "GRACE_MINUTES"
        value = tostring(var.contest_grace_minutes)
      }
      env {
        name  = "UP_CPU"
        value = tostring(var.contest_hub_cpu)
      }
      env {
        name  = "UP_MEMORY"
        value = var.contest_hub_memory
      }
      env {
        name  = "UP_MIN_REPLICAS"
        value = "1"
      }
      env {
        name  = "DOWN_CPU"
        value = tostring(var.hub_cpu)
      }
      env {
        name  = "DOWN_MEMORY"
        value = var.hub_memory
      }
      env {
        name  = "DOWN_MIN_REPLICAS"
        value = tostring(var.min_replicas)
      }
    }
  }

  depends_on = [time_sleep.scaler_roles]
}
