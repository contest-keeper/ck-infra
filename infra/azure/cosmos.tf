# The Hub's future database: Azure Cosmos DB on the free tier (1000 RU/s and 25 GB free for the life of the
# account; only one account per subscription can have it). Only made when cosmos is on. Neon stays until the Hub
# can use this; nothing here changes the running app.
#
# Free tier is a provisioned-throughput account. Serverless is another capacity mode that cannot be switched on
# an existing account: to move later, make a new account and copy the data.

resource "azurerm_cosmosdb_account" "this" {
  count = var.cosmos ? 1 : 0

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

  # A plan that would delete or replace the account (and its data) fails here.
  lifecycle {
    prevent_destroy = true
  }
}

resource "azurerm_cosmosdb_sql_database" "hub" {
  count = var.cosmos ? 1 : 0

  name                = "ckhub"
  resource_group_name = data.azurerm_resource_group.this.name
  account_name        = azurerm_cosmosdb_account.this[0].name
  # Shared by every container and kept at the free amount: anything above 1000 RU/s is billed.
  throughput = 1000
}

# One container; the Hub picks the partition value (the organization, or a fixed one for users and sessions).
resource "azurerm_cosmosdb_sql_container" "hub" {
  count = var.cosmos ? 1 : 0

  name                  = "hub"
  resource_group_name   = data.azurerm_resource_group.this.name
  account_name          = azurerm_cosmosdb_account.this[0].name
  database_name         = azurerm_cosmosdb_sql_database.hub[0].name
  partition_key_paths   = ["/pk"]
  partition_key_version = 2
}

# Read and write the data (built-in "Cosmos DB Built-in Data Contributor"), not the account settings.
resource "azurerm_cosmosdb_sql_role_assignment" "hub" {
  count = var.cosmos ? 1 : 0

  resource_group_name = data.azurerm_resource_group.this.name
  account_name        = azurerm_cosmosdb_account.this[0].name
  role_definition_id  = "${azurerm_cosmosdb_account.this[0].id}/sqlRoleDefinitions/00000000-0000-0000-0000-000000000002"
  principal_id        = azurerm_user_assigned_identity.hub.principal_id
  scope               = azurerm_cosmosdb_account.this[0].id
}
