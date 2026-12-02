# The Hub's database: Azure Cosmos DB on the free tier (1000 RU/s and 25 GB free for the life of the
# account; only one account per subscription can have it). #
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

  # Sonar S6364: keep a week of backups, one copy a day. The first two copies are free; the other five are
  # billed per GB, which is cents while the database is small.
  backup {
    type                = "Periodic"
    interval_in_minutes = 1440
    retention_in_hours  = 168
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
  # Shared by every container and kept at the free amount: anything above 1000 RU/s is billed.
  throughput = 1000
}

# One container; the Hub picks the partition value (the organization, or a fixed one for users and sessions).
resource "azurerm_cosmosdb_sql_container" "hub" {
  name                  = "hub"
  resource_group_name   = data.azurerm_resource_group.this.name
  account_name          = azurerm_cosmosdb_account.this.name
  database_name         = azurerm_cosmosdb_sql_database.hub.name
  partition_key_paths   = ["/pk"]
  partition_key_version = 2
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
