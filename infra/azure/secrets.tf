# The secrets of the Hub and the proxy live in the Key Vault; the Container Apps read them with their own
# identities. Each is written with a write-only value, so it never reaches the Terraform state. The state only
# keeps a fingerprint of the value, which tells Terraform when the value changed and must be written again.

# A new role takes a moment to apply: on a first deploy the deploy identity could not write the secrets yet.
resource "time_sleep" "vault_writer" {
  create_duration = "60s"
  depends_on      = [azurerm_role_assignment.deployer_secrets]
}

# The key role is new on an existing stack, where vault_writer already ran: the key gets its own wait.
resource "time_sleep" "key_writer" {
  create_duration = "60s"
  depends_on      = [azurerm_role_assignment.deployer_keys]
}

locals {
  # 32 bits of SHA-256: enough to see that a value changed, far too little to learn anything about it.
  config_signing_key_fingerprint = var.config_signing_key != "" ? parseint(substr(sha256(var.config_signing_key), 0, 8), 16) : 0
  codeforces                     = nonsensitive(var.codeforces_key != "" && var.codeforces_secret != "") # only whether they are set
  # Secret name in the vault and in the Container App -> value. 
  codeforces_values = {
    "codeforces-key"    = var.codeforces_key
    "codeforces-secret" = var.codeforces_secret
  }
  mail_key_fingerprint = local.mail ? parseint(substr(sha256(azurerm_communication_service.mail[0].primary_key), 0, 8), 16) : 0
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

# Optional: the owner's Codeforces API key and secret, so the Hub can read private gym and group rounds.
resource "azurerm_key_vault_secret" "codeforces" {
  for_each = toset(local.codeforces ? ["codeforces-key", "codeforces-secret"] : [])

  name             = each.key
  key_vault_id     = azurerm_key_vault.this.id
  value_wo         = local.codeforces_values[each.key]
  value_wo_version = parseint(substr(sha256(local.codeforces_values[each.key]), 0, 8), 16)
  tags             = var.tags

  depends_on = [time_sleep.vault_writer]
}

resource "azurerm_role_assignment" "hub_codeforces" {
  for_each = azurerm_key_vault_secret.codeforces

  scope                = each.value.resource_versionless_id
  role_definition_name = "Key Vault Secrets User"
  principal_id         = azurerm_user_assigned_identity.hub.principal_id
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

# CK_SECRET_KEY: the AES-256 key that seals the two-factor secrets and the profile Wi-Fi passwords in the database.
# It must NEVER change once the Hub has used it: a new key makes every sealed value unreadable (staff would have to
# enrol again and every Wi-Fi password be typed in again). So the version is fixed at 1, ignore_changes stops an
# edit to it, and prevent_destroy stops a plan that would delete it. 32 random bytes, base64 encoded.
ephemeral "random_bytes" "secret_key" {
  length = 32
}

resource "azurerm_key_vault_secret" "secret_key" {
  name             = "hub-secret-key"
  key_vault_id     = azurerm_key_vault.this.id
  value_wo         = ephemeral.random_bytes.secret_key.base64
  value_wo_version = 1
  content_type     = "base64, 32 bytes"
  tags             = var.tags

  depends_on = [time_sleep.vault_writer]

  lifecycle {
    ignore_changes  = [value_wo_version]
    prevent_destroy = true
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

resource "azurerm_role_assignment" "hub_secret_key" {
  scope                = azurerm_key_vault_secret.secret_key.resource_versionless_id
  role_definition_name = "Key Vault Secrets User"
  principal_id         = azurerm_user_assigned_identity.hub.principal_id
}

resource "azurerm_role_assignment" "ingress_secret" {
  count = var.outage_queue ? 1 : 0

  scope                = azurerm_key_vault_secret.ingress[0].resource_versionless_id
  role_definition_name = "Key Vault Secrets User"
  principal_id         = azurerm_user_assigned_identity.ingress[0].principal_id
}

# org-data-kek wraps the private key of each organisation's data (recordings, screenshots, alert pictures) and the
# stick secrets, so a copy of the database alone reads none of them. It can only wrap and unwrap: the Hub never
# needs the key material, and Key Vault never hands it out. Losing the key loses every key it wrapped, so a plan
# that would delete or replace it fails here (the vault has purge protection as well).
resource "azurerm_key_vault_key" "org_data_kek" {
  name         = "org-data-kek"
  key_vault_id = azurerm_key_vault.this.id
  key_type     = "RSA"
  key_size     = 3072
  key_opts     = ["wrapKey", "unwrapKey"]
  tags         = var.tags

  depends_on = [time_sleep.key_writer]

  lifecycle {
    prevent_destroy = true
  }
}

# The Hub may use this key and no other thing in the vault: a role on the key alone, like its roles on its own
# secrets (check-hub-roles.test.sh guards it). Key Vault Crypto User cannot create, delete or export a key.
resource "azurerm_role_assignment" "hub_org_data_kek" {
  scope                = azurerm_key_vault_key.org_data_kek.resource_versionless_id
  role_definition_name = "Key Vault Crypto User"
  principal_id         = azurerm_user_assigned_identity.hub.principal_id
}
