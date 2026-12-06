# The secrets of the Hub and the proxy live in the Key Vault; the Container Apps read them with their own
# identities. Each is written with a write-only value, so it never reaches the Terraform state. The state only
# keeps a fingerprint of the value, which tells Terraform when the value changed and must be written again.

# A new role takes a moment to apply: on a first deploy the deploy identity could not write the secrets yet.
resource "time_sleep" "vault_writer" {
  create_duration = "60s"
  depends_on      = [azurerm_role_assignment.deployer_secrets]
}

locals {
  # 32 bits of SHA-256: enough to see that a value changed, far too little to learn anything about it.
  config_signing_key_fingerprint = var.config_signing_key != "" ? parseint(substr(sha256(var.config_signing_key), 0, 8), 16) : 0
  mail_key_fingerprint           = local.mail ? parseint(substr(sha256(azurerm_communication_service.mail[0].primary_key), 0, 8), 16) : 0
}

resource "azurerm_key_vault_secret" "config_signing_key" {
  count = var.config_signing_key != "" ? 1 : 0

  name             = "hub-config-signing-key"
  key_vault_id     = azurerm_key_vault.this.id
  value_wo         = var.config_signing_key
  value_wo_version = local.config_signing_key_fingerprint
  content_type     = "base64 seed"
  tags             = var.tags

  depends_on = [time_sleep.vault_writer]
}

# Made fresh, never stored: version 1 is written once, and Terraform does not write it again unless the version
# is raised (which changes the secret for the Hub and the proxy together).
ephemeral "random_password" "ingress" {
  count = var.outage_queue ? 1 : 0

  length  = 48
  special = false
}

resource "azurerm_key_vault_secret" "ingress" {
  count = var.outage_queue ? 1 : 0

  name             = "ingress-secret"
  key_vault_id     = azurerm_key_vault.this.id
  value_wo         = ephemeral.random_password.ingress[0].result
  value_wo_version = 1
  tags             = var.tags

  depends_on = [time_sleep.vault_writer]
}

# The proxy's secret used to be a random_password resource, which kept its value in the state. Forget it there;
# there is nothing to delete in Azure.
removed {
  from = random_password.ingress

  lifecycle {
    destroy = false
  }
}

resource "azurerm_key_vault_secret" "mail_key" {
  count = local.mail ? 1 : 0

  name             = "mail-key"
  key_vault_id     = azurerm_key_vault.this.id
  value_wo         = azurerm_communication_service.mail[0].primary_key
  value_wo_version = local.mail_key_fingerprint
  tags             = var.tags

  depends_on = [time_sleep.vault_writer]
}

# The vault also keeps the Forge update signing key, and the Hub and the proxy face the internet, so neither has a
# role on the vault: each may read only its own secrets (check-hub-roles.test.sh guards the vault rule).
resource "azurerm_role_assignment" "hub_config_signing_key" {
  count = var.config_signing_key != "" ? 1 : 0

  scope                = azurerm_key_vault_secret.config_signing_key[0].resource_versionless_id
  role_definition_name = "Key Vault Secrets User"
  principal_id         = azurerm_user_assigned_identity.hub.principal_id
}

resource "azurerm_role_assignment" "hub_ingress_secret" {
  count = var.outage_queue ? 1 : 0

  scope                = azurerm_key_vault_secret.ingress[0].resource_versionless_id
  role_definition_name = "Key Vault Secrets User"
  principal_id         = azurerm_user_assigned_identity.hub.principal_id
}

resource "azurerm_role_assignment" "hub_mail_key" {
  count = local.mail ? 1 : 0

  scope                = azurerm_key_vault_secret.mail_key[0].resource_versionless_id
  role_definition_name = "Key Vault Secrets User"
  principal_id         = azurerm_user_assigned_identity.hub.principal_id
}

resource "azurerm_role_assignment" "ingress_secret" {
  count = var.outage_queue ? 1 : 0

  scope                = azurerm_key_vault_secret.ingress[0].resource_versionless_id
  role_definition_name = "Key Vault Secrets User"
  principal_id         = azurerm_user_assigned_identity.ingress[0].principal_id
}
