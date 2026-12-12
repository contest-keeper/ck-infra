# Offline tests of the org data key: the providers are mocked, so no Azure call is made.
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

# org-data-kek wraps the private key of each organisation's data (recordings, screenshots) and the stick secrets.
# Losing it loses every wrapped key, and a key that can do more than wrap and unwrap is more than the Hub needs.
run "the_key_only_wraps_and_unwraps" {
  command = plan
  assert {
    condition     = azurerm_key_vault_key.org_data_kek.name == "org-data-kek" && azurerm_key_vault_key.org_data_kek.key_type == "RSA" && azurerm_key_vault_key.org_data_kek.key_size >= 3072
    error_message = "org-data-kek is an RSA key of at least 3072 bits (RSA-OAEP-256 wrapping)."
  }
  assert {
    condition     = toset(azurerm_key_vault_key.org_data_kek.key_opts) == toset(["wrapKey", "unwrapKey"])
    error_message = "The key may only wrap and unwrap: no sign, no decrypt of arbitrary data."
  }
}

# The scope and the principal are known only after apply, so check-hub-roles.test.sh checks them in the source.
run "the_hub_gets_the_crypto_user_role" {
  command = plan
  assert {
    condition     = azurerm_role_assignment.hub_org_data_kek.role_definition_name == "Key Vault Crypto User"
    error_message = "The Hub needs Key Vault Crypto User on the key: wrap and unwrap, nothing that creates, deletes or exports."
  }
}

run "the_hub_gets_the_versionless_key_url" {
  command = plan

  override_resource {
    target          = azurerm_key_vault_key.org_data_kek
    override_during = plan
    values = {
      versionless_id          = "https://test-vault.vault.azure.net/keys/org-data-kek"
      resource_versionless_id = "/subscriptions/00000000-0000-0000-0000-000000000002/resourceGroups/rg-ckhub/providers/Microsoft.KeyVault/vaults/test-vault/keys/org-data-kek"
    }
  }

  assert {
    condition     = one([for env in azurerm_container_app.hub.template[0].container[0].env : env.value if env.name == "CK_ORG_DATA_KEK_URL"]) == "https://test-vault.vault.azure.net/keys/org-data-kek"
    error_message = "CK_ORG_DATA_KEK_URL must be the versionless HTTPS URL of org-data-kek."
  }
}
