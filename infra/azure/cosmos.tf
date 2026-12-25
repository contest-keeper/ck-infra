# The Hub's database: Azure Cosmos DB on the free tier (1000 RU/s and 25 GB free for the life of the
# account; only one account per subscription can have it; with autoscale the first 1000 RU/s of each hour are free).
# Free tier is a provisioned-throughput account. Serverless is another capacity mode that cannot be switched on
# an existing account: to move later, make a new account and copy the data.

resource "azurerm_cosmosdb_account" "this" {
  name                = "cosmos-${local.base}"
  resource_group_name = data.azurerm_resource_group.this.name
  location            = data.azurerm_resource_group.this.location
  offer_type          = "Standard"
  kind                = "GlobalDocumentDB"
  free_tier_enabled   = true
  # No account keys: only the identity below signs in, with an Azure AD token.
  local_authentication_enabled = false
  minimal_tls_version          = "Tls12"
  tags                         = var.tags

  consistency_policy {
    consistency_level = "Session"
  }

  geo_location {
    location          = data.azurerm_resource_group.this.location
    failover_priority = 0
  }

  # Sonar S6378: a managed identity of its own. It is free and nothing uses it yet.
  identity {
    type = "SystemAssigned"
  }

  # Continuous backup with 7 days of history: restore to any second, not just to last night's copy. The 7-day tier
  # costs nothing extra. Moving from the daily copies is one-way: it cannot be switched back.
  backup {
    type = "Continuous"
    tier = "Continuous7Days"
  }

  # A plan that would delete or replace the account (and its data) fails here.
  lifecycle {
    prevent_destroy = true
  }
}

resource "azurerm_cosmosdb_sql_database" "hub" {
  name                = "ckhub"
  resource_group_name = data.azurerm_resource_group.this.name
  account_name        = azurerm_cosmosdb_account.this.name
  # Shared by every container. Manual 1000 RU/s is the free amount: past it requests fail with 429, they cost nothing.
  # With cosmos_autoscale_max_throughput set (develop and production: 4000) the database scales between 10 percent
  # of that and the maximum, and the hours above 1000 RU/s are billed. The provider does not switch an existing
  # database between manual and autoscale: see the variable.
  throughput = var.cosmos_autoscale_max_throughput == null ? 1000 : null

  dynamic "autoscale_settings" {
    for_each = var.cosmos_autoscale_max_throughput == null ? [] : [var.cosmos_autoscale_max_throughput]
    content {
      max_throughput = autoscale_settings.value
    }
  }
}

locals {
  # Every field a query names in WHERE or ORDER BY. Nested and array paths use Cosmos's /a/b/? and /a/[]/? forms.
  # Not "id": Cosmos always indexes it and refuses a policy that names it.
  cosmos_indexed_paths = [for p in [
    "pk", "kind", "stick", "boot", "org", "org_id", "user_id", "contest", "contest_id", "judge", "email_lower",
    "token_hash", "state", "media", "action", "current", "file", "pending", "staff", "preregistered", "claimed",
    "version", "duration_s", "ord", "seq", "received_us", "started_us", "created_us", "completed_us", "expires_us",
    "from_us", "to_us", "until_us", "ended_us", "last_us", "first_us", "hour_us", "at_us", "delete_after_us",
    "size", "used_us", "verified_us", "deleted_us", "seen_us", "recorded_us", "last_asked_us", "stored_us", "event/kind",
    "handles/[]",
  ] : "/${p}/?"]
}

# One container; the Hub picks the partition value (the organization, or a fixed one for users and sessions).
resource "azurerm_cosmosdb_sql_container" "hub" {
  name                  = "hub"
  resource_group_name   = data.azurerm_resource_group.this.name
  account_name          = azurerm_cosmosdb_account.this.name
  database_name         = azurerm_cosmosdb_sql_database.hub.name
  partition_key_paths   = ["/pk"]
  partition_key_version = 2

  # Index only what the Hub's queries filter or sort on (ck-hub cosmos_store). Everything else is left out, which
  # cuts the RU cost of every write. ORDER BY on a path that is not indexed FAILS, so a new query that sorts on a
  # new path needs the path added here first. There is no composite index: no Hub query sorts on more than one path. Changing this re-indexes the container in the background.
  indexing_policy {
    indexing_mode = "consistent"

    dynamic "included_path" {
      for_each = local.cosmos_indexed_paths
      content {
        path = included_path.value
      }
    }

    excluded_path {
      path = "/*"
    }
  }
}

# Read and write the data (built-in "Cosmos DB Built-in Data Contributor"), not the account settings.
resource "azurerm_cosmosdb_sql_role_assignment" "hub" {
  resource_group_name = data.azurerm_resource_group.this.name
  account_name        = azurerm_cosmosdb_account.this.name
  role_definition_id  = "${azurerm_cosmosdb_account.this.id}/sqlRoleDefinitions/00000000-0000-0000-0000-000000000002"
  principal_id        = azurerm_user_assigned_identity.hub.principal_id
  scope               = azurerm_cosmosdb_account.this.id
}

# The resources were made one at a time behind a flag (count); they are made always now.
moved {
  from = azurerm_cosmosdb_account.this[0]
  to   = azurerm_cosmosdb_account.this
}

moved {
  from = azurerm_cosmosdb_sql_database.hub[0]
  to   = azurerm_cosmosdb_sql_database.hub
}

moved {
  from = azurerm_cosmosdb_sql_container.hub[0]
  to   = azurerm_cosmosdb_sql_container.hub
}

moved {
  from = azurerm_cosmosdb_sql_role_assignment.hub[0]
  to   = azurerm_cosmosdb_sql_role_assignment.hub
}
