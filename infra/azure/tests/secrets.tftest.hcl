# Plans against made-up providers: nothing here reaches Azure or Cloudflare.

mock_provider "azurerm" {
  mock_data "azurerm_client_config" {
    defaults = {
      tenant_id       = "00000000-0000-0000-0000-000000000000"
      subscription_id = "00000000-0000-0000-0000-000000000002"
      object_id       = "00000000-0000-0000-0000-000000000001"
    }
  }

  mock_data "azurerm_resource_group" {
    defaults = {
      id       = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-ckhub"
      location = "westeurope"
    }
  }
}

mock_provider "cloudflare" {}
mock_provider "random" {}
mock_provider "time" {}

override_resource {
  target = azurerm_email_communication_service_domain.mail
  values = {
    id = "/subscriptions/00000000-0000-0000-0000-000000000002/resourceGroups/rg-ckhub/providers/Microsoft.Communication/emailServices/ecs/domains/mail.example.test"
    verification_records = [{
      domain = [{ name = "@", type = "TXT", value = "ms-domain-verification=x", ttl = 3600 }]
      spf    = [{ name = "@", type = "TXT", value = "v=spf1 include:spf.protection.outlook.com -all", ttl = 3600 }]
      dkim   = [{ name = "selector1-azurecomm-prod-net._domainkey", type = "CNAME", value = "a.example.net", ttl = 3600 }]
      dkim2  = [{ name = "selector2-azurecomm-prod-net._domainkey", type = "CNAME", value = "b.example.net", ttl = 3600 }]
    }]
  }
}

variables {
  image              = "ghcr.io/contest-keeper/ck-hub:test"
  config_signing_key = "a-test-seed-that-is-not-a-real-key"
  outage_queue       = true
  custom_domain      = "hub.example.test"
  mail_domain        = "mail.example.test"
  cloudflare_zone_id = "0123456789abcdef0123456789abcdef"
}

run "secrets_come_from_the_key_vault" {
  command = plan

  # A plain value here would be kept in the Terraform state.
  assert {
    condition     = alltrue([for s in azurerm_container_app.hub.secret : s.value == null if s.name != "registry-password"])
    error_message = "The Hub's secrets must be Key Vault references, not values."
  }

  assert {
    condition     = alltrue([for s in azurerm_container_app.ingress[0].secret : s.value == null if s.name != "registry-password"])
    error_message = "The proxy's secrets must be Key Vault references, not values."
  }

  assert {
    condition     = length(azurerm_key_vault_secret.config_signing_key) == 1 && length(azurerm_key_vault_secret.ingress) == 1 && length(azurerm_key_vault_secret.mail_key) == 1
    error_message = "The signing key, the proxy secret and the mail key must each be a Key Vault secret."
  }

  assert {
    condition = (
      length([for s in azurerm_container_app.hub.secret : s if s.name == "secret-key" && s.value == null]) == 1 &&
      length([for e in azurerm_container_app.hub.template[0].container[0].env : e if e.name == "CK_SECRET_KEY" && e.secret_name == "secret-key" && e.value == null]) == 1
    )
    error_message = "CK_SECRET_KEY must be a secret env var that points at a Key Vault reference, never a plain value."
  }

  assert {
    condition     = azurerm_key_vault_secret.secret_key.value_wo_version == 1
    error_message = "The secret key must stay at version 1: a new key makes every sealed value unreadable."
  }

  assert {
    condition     = azurerm_container_app.hub.ingress[0].external_enabled == true
    error_message = "When the proxy does not serve the domain yet, the Hub remains externally reachable."
  }

  assert {
    condition     = one(one(azurerm_storage_account.downloads.blob_properties).delete_retention_policy).days >= 7
    error_message = "Blob soft-delete must be enabled on the downloads storage account."
  }
}

run "hub_ingress_is_internal_when_proxy_serves_domain" {
  command = plan

  variables {
    ingress_serves_domain = true
  }

  assert {
    condition     = azurerm_container_app.hub.ingress[0].external_enabled == false
    error_message = "When the proxy serves the custom domain, direct external ingress on the Hub must be disabled."
  }
}

run "no_signing_key_means_no_secret" {
  command = plan

  variables {
    config_signing_key = ""
  }

  assert {
    condition     = length(azurerm_key_vault_secret.config_signing_key) == 0
    error_message = "Without a signing key there is nothing to store."
  }
}

run "codeforces_credentials_are_optional" {
  command = plan

  assert {
    condition     = length(azurerm_key_vault_secret.codeforces) == 0 && !anytrue([for e in azurerm_container_app.hub.template[0].container[0].env : startswith(e.name, "CK_CODEFORCES")])
    error_message = "Without Codeforces credentials the Hub gets no secret and no variable."
  }
}

run "codeforces_credentials_reach_the_hub_as_vault_references" {
  command = plan

  variables {
    codeforces_key    = "test-key"
    codeforces_secret = "test-secret"
  }

  assert {
    condition     = length(azurerm_key_vault_secret.codeforces) == 2 && length(azurerm_role_assignment.hub_codeforces) == 2
    error_message = "Both Codeforces secrets need a vault secret and a read role for the Hub."
  }

  assert {
    condition     = length([for e in azurerm_container_app.hub.template[0].container[0].env : e if startswith(e.name, "CK_CODEFORCES") && e.value == null && e.secret_name != null]) == 2
    error_message = "CK_CODEFORCES_KEY and CK_CODEFORCES_SECRET must come from Container App secrets, not plain values."
  }
}

run "codeforces_needs_both_values" {
  command = plan

  variables {
    codeforces_key = "test-key"
  }

  expect_failures = [var.codeforces_secret]
}

