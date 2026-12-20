data "azurerm_client_config" "current" {}

resource "random_string" "suffix" {
  length  = 5
  upper   = false
  special = false
}

locals {
  suffix = random_string.suffix.result
  # <environment>-<region>, or just <environment> when no region code is set (Microsoft's <type>-<workload>-<env>-<region>-<instance>).
  env_region = var.region_code == "" ? var.environment : "${var.environment}-${var.region_code}"
  # Microsoft's naming convention (Cloud Adoption Framework): <type>-<workload>-<environment>-<instance>, with the
  # type abbreviations of its resource-abbreviations table. legacy_names keeps the names made before it, which end in
  # a random suffix: a rename means deleting the resource, so an existing environment keeps them until it is moved.
  base = var.legacy_names ? "${var.name}-${local.suffix}" : "${var.name}-${local.env_region}-001"
  names = {
    key_vault        = var.legacy_names ? "kv-${var.name}-${local.suffix}" : "kv-${local.base}"
    downloads        = var.legacy_names ? "${var.name}dl${local.suffix}" : "st${var.name}${replace(local.env_region, "-", "")}001"
    hub_identity     = var.legacy_names ? "id-${local.base}" : "id-${var.name}-hub-${local.env_region}-001"
    publish_identity = var.legacy_names ? "id-${local.base}-image-publish" : "id-${var.name}-publish-${local.env_region}-001"
    ingress_identity = var.legacy_names ? "id-${local.base}-ingress" : "id-${var.name}-ingress-${local.env_region}-001"
    hub_app          = var.legacy_names ? "ca-${local.base}" : "ca-${var.name}-hub-${local.env_region}-001"
    ingress_app      = var.legacy_names ? "ca-${local.base}-in" : "ca-${var.name}-ingress-${local.env_region}-001"
    scaler_identity  = var.legacy_names ? "id-${local.base}-scaler" : "id-${var.name}-scaler-${local.env_region}-001"
    scaler_job       = var.legacy_names ? "caj-${local.base}-scaler" : "caj-${var.name}-scaler-${local.env_region}-001"
    service_bus      = var.legacy_names ? "sb-${local.base}" : "sbns-${local.base}"
    communication    = var.legacy_names ? "cs-${local.base}" : "acs-${local.base}"
  }
}

# Made by bootstrap.sh, so the identity that deploys needs rights on this one group only.
data "azurerm_resource_group" "this" {
  name = var.resource_group_name
}

# ---------------------------------------------------------------- database

# The database is Cosmos DB (cosmos.tf).

# ---------------------------------------------------------------- secrets

resource "azurerm_key_vault" "this" {
  name                       = local.names.key_vault
  resource_group_name        = data.azurerm_resource_group.this.name
  location                   = data.azurerm_resource_group.this.location
  tenant_id                  = data.azurerm_client_config.current.tenant_id
  sku_name                   = "standard"
  rbac_authorization_enabled = true
  purge_protection_enabled   = true
  soft_delete_retention_days = 30
  tags                       = var.tags

  # A plan that would delete or replace the vault fails here instead of being applied.
  lifecycle {
    prevent_destroy = true
  }
}

resource "azurerm_role_assignment" "deployer_secrets" {
  scope                = azurerm_key_vault.this.id
  role_definition_name = "Key Vault Secrets Officer"
  principal_id         = data.azurerm_client_config.current.object_id
}

# Making the org-data-kek key (secrets.tf) needs a key role as well: Secrets Officer covers secrets only.
resource "azurerm_role_assignment" "deployer_keys" {
  scope                = azurerm_key_vault.this.id
  role_definition_name = "Key Vault Crypto Officer"
  principal_id         = data.azurerm_client_config.current.object_id
}

# ---------------------------------------------------------------- downloads

# Installers live in a private container. The Hub sends visitors to a link that works for a few
# minutes, signed with this account's key, so the storage address is never public.
resource "azurerm_storage_account" "downloads" {
  name                            = local.names.downloads
  resource_group_name             = data.azurerm_resource_group.this.name
  location                        = data.azurerm_resource_group.this.location
  account_tier                    = "Standard"
  account_replication_type        = "LRS"
  account_kind                    = "StorageV2"
  min_tls_version                 = "TLS1_2"
  https_traffic_only_enabled      = true
  allow_nested_items_to_be_public = false
  # No account key can sign or read anything: the Hub signs links with its identity, and the publish
  # workflow uploads with the deploy identity (its data role comes from bootstrap.sh). Apply this only
  # after publish-download.yml uses `--auth-mode login`, or the publish step fails.
  shared_access_key_enabled = false
  tags                      = merge(var.tags, { component = "downloads" })

  # A deleted or overwritten recording or installer can be brought back for soft_delete_days (two weeks by default;
  # develop sets 1). Soft delete is free apart from the space the old copies use.
  blob_properties {
    delete_retention_policy {
      days = var.soft_delete_days
    }
    container_delete_retention_policy {
      days = var.soft_delete_days
    }
  }

  # Sonar S6378: a managed identity of its own. It is free and nothing uses it yet.
  identity {
    type = "SystemAssigned"
  }

  # A plan that would delete or replace the account (and the recordings in it) fails here.
  lifecycle {
    prevent_destroy = true
  }
}

resource "azurerm_storage_container" "downloads" {
  name                  = "downloads"
  storage_account_id    = azurerm_storage_account.downloads.id
  container_access_type = "private"
}

# Recordings sticks upload (screen video and snapshots) go to their own private container in the same
# account. Only the Hub reads and writes it, with short-lived links signed by the account key. The
# Hub deletes a recording when its retention has passed.
resource "azurerm_storage_container" "recordings" {
  name                  = "recordings"
  storage_account_id    = azurerm_storage_account.downloads.id
  container_access_type = "private"
}

# If the Hub cannot delete a recording (a bug, an outage past its retention), storage still does. Contestants'
# screen recordings must not outlive the longest retention. Only when recordings_max_age_days or
# downloads_max_age_days is set (Azure allows one management policy per storage account).
resource "azurerm_storage_management_policy" "recordings" {
  count              = (var.recordings_max_age_days > 0 || var.downloads_max_age_days > 0) ? 1 : 0
  storage_account_id = azurerm_storage_account.downloads.id

  dynamic "rule" {
    for_each = var.recordings_max_age_days > 0 ? [1] : []

    content {
      name    = "recordings-max-age"
      enabled = true

      filters {
        prefix_match = ["${azurerm_storage_container.recordings.name}/"]
        blob_types   = ["blockBlob"]
      }

      actions {
        base_blob {
          delete_after_days_since_modification_greater_than = var.recordings_max_age_days
        }
      }
    }
  }

  dynamic "rule" {
    for_each = var.downloads_max_age_days > 0 ? [1] : []

    content {
      name    = "downloads-max-age"
      enabled = true

      filters {
        prefix_match = ["${azurerm_storage_container.downloads.name}/"]
        blob_types   = ["blockBlob"]
      }

      actions {
        base_blob {
          delete_after_days_since_modification_greater_than = var.downloads_max_age_days
        }
      }
    }
  }
}

# ---------------------------------------------------------------- the Hub's identity

# The Hub signs in to Azure as this identity: no key or password in the app. It is made before the app
# because the app's secret refers to it. The roles are the least it needs. It has no role on the Key Vault
# itself (the vault also holds the Forge update signing key, which nothing the Hub does reads); instead, it
# may read only its own secrets (secrets.tf), one role per secret.
resource "azurerm_user_assigned_identity" "hub" {
  name                = local.names.hub_identity
  resource_group_name = data.azurerm_resource_group.this.name
  location            = data.azurerm_resource_group.this.location
  tags                = var.tags
}

# Asks storage for a user delegation key, which signs the short-lived download and upload links
# (replaces the account key). It lets the holder sign links but not read or write any blob by itself.
resource "azurerm_role_assignment" "hub_delegator" {
  scope                = azurerm_storage_account.downloads.id
  role_definition_name = "Storage Blob Delegator"
  principal_id         = azurerm_user_assigned_identity.hub.principal_id
}

# What a link may then reach: installers are only read, recordings are written, read and deleted.
resource "azurerm_role_assignment" "hub_downloads" {
  scope                = azurerm_storage_container.downloads.id
  role_definition_name = "Storage Blob Data Reader"
  principal_id         = azurerm_user_assigned_identity.hub.principal_id
}

resource "azurerm_role_assignment" "hub_recordings" {
  scope                = azurerm_storage_container.recordings.id
  role_definition_name = "Storage Blob Data Contributor"
  principal_id         = azurerm_user_assigned_identity.hub.principal_id
}

# New role assignments take a moment to apply, and the app reads the secret as it starts.
resource "time_sleep" "hub_roles" {
  create_duration = "60s"
  # Waits again when a secret role is made anew, so the Hub never starts before it may read its secrets.
  triggers = {
    secret_roles = join(",", concat(
      azurerm_role_assignment.hub_config_signing_key[*].id,
      azurerm_role_assignment.hub_ingress_secret[*].id,
      azurerm_role_assignment.hub_mail_key[*].id,
      values(azurerm_role_assignment.hub_codeforces)[*].id,
      [azurerm_role_assignment.hub_secret_key.id],
    ))
  }
  depends_on = [
    azurerm_role_assignment.hub_delegator,
    azurerm_role_assignment.hub_downloads,
    azurerm_role_assignment.hub_recordings,
    azurerm_role_assignment.hub_queue,
  ]
}

# ---------------------------------------------------------------- the Hub

# Where the Hub runs. By default it gets an environment of its own. When shared_environment_name is set it joins
# an existing one instead (a subscription may allow only one regular environment, and only a regular one can
# have a custom domain). The shared one is only read here: its owner keeps it.
locals {
  own_environment = var.shared_environment_name == ""
}

data "azurerm_container_app_environment" "shared" {
  count               = local.own_environment ? 0 : 1
  name                = var.shared_environment_name
  resource_group_name = var.shared_environment_resource_group
}

moved {
  from = azurerm_log_analytics_workspace.this
  to   = azurerm_log_analytics_workspace.this[0]
}

moved {
  from = azurerm_container_app_environment.this
  to   = azurerm_container_app_environment.this[0]
}

resource "azurerm_log_analytics_workspace" "this" {
  count               = local.own_environment ? 1 : 0
  name                = "log-${local.base}"
  resource_group_name = data.azurerm_resource_group.this.name
  location            = data.azurerm_resource_group.this.location
  sku                 = "PerGB2018"
  retention_in_days   = 30
  # Limits what a crash loop or a flood of requests can cost: past the cap, logs are dropped until the next day.
  # Best effort, not a spending limit: Azure stops with some delay and bills what got in.
  daily_quota_gb = var.log_daily_quota_gb
  tags           = var.tags
}

# Send Key Vault audit events to the Hub's Log Analytics workspace so secret reads and key operations are logged.
resource "azurerm_monitor_diagnostic_setting" "key_vault" {
  count                      = local.own_environment ? 1 : 0
  name                       = "kv-audit-logs"
  target_resource_id         = azurerm_key_vault.this.id
  log_analytics_workspace_id = azurerm_log_analytics_workspace.this[0].id

  enabled_log {
    category = "AuditEvent"
  }
}

# Azure Advisor: "log-analytics" sends logs through the retiring HTTP Data Collector API. "azure-monitor" sends them
# through the diagnostic setting below into the same workspace at the same price (tables ContainerAppConsoleLogs and
# ContainerAppSystemLogs instead of the *_CL ones; nothing in the repositories queries those).
resource "azurerm_container_app_environment" "this" {
  count               = local.own_environment ? 1 : 0
  name                = "cae-${local.base}"
  resource_group_name = data.azurerm_resource_group.this.name
  location            = data.azurerm_resource_group.this.location
  logs_destination    = "azure-monitor"
  tags                = var.tags

  workload_profile {
    name                  = "Consumption"
    workload_profile_type = "Consumption"
  }
}

# Without it the environment's logs are only streamed, never kept.
resource "azurerm_monitor_diagnostic_setting" "environment" {
  count                      = local.own_environment ? 1 : 0
  name                       = "app-logs"
  target_resource_id         = azurerm_container_app_environment.this[0].id
  log_analytics_workspace_id = azurerm_log_analytics_workspace.this[0].id

  enabled_log {
    category = "ContainerAppConsoleLogs"
  }
  enabled_log {
    category = "ContainerAppSystemLogs"
  }
}

# Who changed or deleted data, into the same workspace (audit_logs, production only). Only the cheap categories: writes
# and deletes, never reads, which at a heartbeat every 20 s would fill the daily log cap the Hub's own logs share.
locals {
  audit_log_targets = local.own_environment && var.audit_logs ? merge(
    {
      cosmos  = { id = azurerm_cosmosdb_account.this.id, categories = ["ControlPlaneRequests"] }
      storage = { id = "${azurerm_storage_account.downloads.id}/blobServices/default", categories = ["StorageWrite", "StorageDelete"] }
    },
    var.outage_queue ? { service_bus = { id = azurerm_servicebus_namespace.this[0].id, categories = ["OperationalLogs"] } } : {},
    local.mail ? { mail = { id = azurerm_communication_service.mail[0].id, categories = ["EmailSendMailOperational"] } } : {},
  ) : {}
}

resource "azurerm_monitor_diagnostic_setting" "audit" {
  for_each                   = local.audit_log_targets
  name                       = "audit-logs"
  target_resource_id         = each.value.id
  log_analytics_workspace_id = azurerm_log_analytics_workspace.this[0].id

  dynamic "enabled_log" {
    for_each = each.value.categories

    content {
      category = enabled_log.value
    }
  }
}

resource "azurerm_container_app" "hub" {
  name                         = local.names.hub_app
  resource_group_name          = data.azurerm_resource_group.this.name
  container_app_environment_id = local.own_environment ? azurerm_container_app_environment.this[0].id : data.azurerm_container_app_environment.shared[0].id
  revision_mode                = "Single"
  tags                         = var.tags

  identity {
    type         = "UserAssigned"
    identity_ids = [azurerm_user_assigned_identity.hub.id]
  }

  # The key the Hub signs stick settings with. Without it the Hub answers 503 to a signing request.
  dynamic "secret" {
    for_each = var.config_signing_key != "" ? [1] : []

    content {
      name                = "config-signing-key"
      key_vault_secret_id = azurerm_key_vault_secret.config_signing_key[0].versionless_id
      identity            = azurerm_user_assigned_identity.hub.id
    }
  }

  # What the proxy in front of the Hub proves itself with.
  dynamic "secret" {
    for_each = var.outage_queue ? [1] : []

    content {
      name                = "ingress-secret"
      key_vault_secret_id = azurerm_key_vault_secret.ingress[0].versionless_id
      identity            = azurerm_user_assigned_identity.hub.id
    }
  }

  # Seals the two-factor secrets and Wi-Fi passwords. Never rotate it (see secrets.tf).
  secret {
    name                = "secret-key"
    key_vault_secret_id = azurerm_key_vault_secret.secret_key.versionless_id
    identity            = azurerm_user_assigned_identity.hub.id
  }

  # Optional Codeforces API credentials (secrets.tf); without them the Hub reads public rounds only.
  dynamic "secret" {
    for_each = azurerm_key_vault_secret.codeforces

    content {
      name                = secret.key
      key_vault_secret_id = secret.value.versionless_id
      identity            = azurerm_user_assigned_identity.hub.id
    }
  }

  dynamic "secret" {
    for_each = local.mail ? [1] : []

    content {
      name                = "mail-key"
      key_vault_secret_id = azurerm_key_vault_secret.mail_key[0].versionless_id
      identity            = azurerm_user_assigned_identity.hub.id
    }
  }

  # The image is private, so Azure signs in to ghcr.io with a token that can only read packages. It is still a
  # plain Container App secret (and so in the state): moving it to the Key Vault waits until a develop deploy
  # shows that Container Apps pulls with a Key Vault reference.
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

  ingress {
    # Once the proxy serves the custom domain, keep the Hub reachable only inside the Container Apps environment.
    external_enabled           = !var.ingress_serves_domain
    target_port                = 8088
    transport                  = "auto"
    allow_insecure_connections = false

    traffic_weight {
      latest_revision = true
      percentage      = 100
    }
  }

  # Waits for the roles only. Mail is not in this list on purpose: a mail domain that fails its verification
  # (DNS lag, an Azure error) would otherwise stop every deploy of the Hub, a rollback included. The Hub logs and
  # drops a mail it cannot send until the sender is linked; the run still fails at the mail step.
  depends_on = [
    time_sleep.hub_roles,
  ]

  # The contest-mode job sets the Hub's cpu, memory and min replicas (contest_mode.tf), so Terraform must not set
  # them back on the next deploy. Always ignored, because ignore_changes cannot depend on a variable. They are
  # still used when the app is first made. To change the normal size afterwards, change hub_cpu, hub_memory and
  # min_replicas (the contest-mode job applies them when no contest is near), or run `az containerapp update`
  # by hand where contest mode is off.
  lifecycle {
    ignore_changes = [
      template[0].min_replicas,
      template[0].container[0].cpu,
      template[0].container[0].memory,
    ]
  }

  # One copy only: login lockouts are counted in the Hub's memory.
  template {
    min_replicas = var.min_replicas
    max_replicas = 1

    container {
      name   = "hub"
      image  = var.image
      cpu    = var.hub_cpu
      memory = var.hub_memory

      # Cosmos DB: the Hub signs in with its identity (AZURE_CLIENT_ID below), so there is no password.
      env {
        name  = "CK_COSMOS_ENDPOINT"
        value = azurerm_cosmosdb_account.this.endpoint
      }

      env {
        name  = "CK_COSMOS_REGION"
        value = azurerm_cosmosdb_account.this.location
      }

      # Names the identity that signs storage links.
      env {
        name  = "AZURE_CLIENT_ID"
        value = azurerm_user_assigned_identity.hub.client_id
      }

      env {
        name  = "CK_DOWNLOAD_ACCOUNT"
        value = azurerm_storage_account.downloads.name
      }

      env {
        name  = "CK_DOWNLOAD_CONTAINER"
        value = azurerm_storage_container.downloads.name
      }

      env {
        name  = "CK_RECORDINGS_CONTAINER"
        value = azurerm_storage_container.recordings.name
      }

      env {
        name  = "CK_ORG_DATA_KEK_URL"
        value = azurerm_key_vault_key.org_data_kek.versionless_id
      }

      # The privacy notice and the terms the page and the mail link to.
      dynamic "env" {
        for_each = var.legal_url != "" ? [1] : []

        content {
          name  = "CK_LEGAL_URL"
          value = var.legal_url
        }
      }

      # What waited while the Hub could not be reached.
      dynamic "env" {
        for_each = var.outage_queue ? {
          CK_QUEUE_URL         = local.queue_url
          CK_QUEUE_RESOURCE_ID = azurerm_servicebus_queue.reports[0].id
        } : {}

        content {
          name  = env.key
          value = env.value
        }
      }

      dynamic "env" {
        for_each = var.outage_queue ? [1] : []

        content {
          name        = "CK_INGRESS_SECRET"
          secret_name = "ingress-secret"
        }
      }

      dynamic "env" {
        for_each = var.config_signing_key != "" ? [1] : []

        content {
          name        = "CK_CONFIG_SIGNING_KEY"
          secret_name = "config-signing-key"
        }
      }

      dynamic "env" {
        for_each = local.codeforces ? { CK_CODEFORCES_KEY = "codeforces-key", CK_CODEFORCES_SECRET = "codeforces-secret" } : {}

        content {
          name        = env.key
          secret_name = env.value
        }
      }

      env {
        name        = "CK_SECRET_KEY"
        secret_name = "secret-key"
      }

      dynamic "env" {
        for_each = local.mail_env

        content {
          name        = env.value.name
          value       = env.value.value
          secret_name = env.value.secret_name
        }
      }

      liveness_probe {
        transport = "HTTP"
        path      = "/"
        port      = 8088
      }

      # Readiness checks Cosmos; liveness stays on "/" so a database outage cannot restart-loop the Hub.
      readiness_probe {
        transport = "HTTP"
        path      = "/healthz"
        port      = 8088
      }
    }
  }

}

# ---------------------------------------------------------------- custom domain

locals {
  # Both the hostname and the zone it lives in are needed for Terraform to make the DNS records.
  manage_dns = var.custom_domain != "" && var.cloudflare_zone_id != ""

  # The app the custom domain leads to: the proxy once the cut over is made, the Hub until then.
  front = var.ingress_serves_domain ? azurerm_container_app.ingress[0] : azurerm_container_app.hub
}

# The records Azure looks for before it adds the name. "DNS only" unless the Hub is behind Cloudflare
# (hub_cloudflare.tf): a proxied record hides the CNAME from Azure's managed certificate check, so that mode uses its
# own certificate. A new name must first be deployed with hub_behind_cloudflare off, so Azure can add it.
resource "cloudflare_dns_record" "hub_cname" {
  count   = local.manage_dns ? 1 : 0
  zone_id = var.cloudflare_zone_id
  name    = var.custom_domain
  type    = "CNAME"
  content = local.front.ingress[0].fqdn
  ttl     = 1
  proxied = local.hub_cf
  comment = "Keeper Hub (${var.name}), made by Terraform"
}

resource "cloudflare_dns_record" "hub_verification" {
  count   = local.manage_dns ? 1 : 0
  zone_id = var.cloudflare_zone_id
  name    = "asuid.${var.custom_domain}"
  type    = "TXT"
  content = local.front.custom_domain_verification_id
  ttl     = 1
  comment = "Azure domain check for Keeper Hub (${var.name}), made by Terraform"
}

# A new record takes a moment to reach the resolvers Azure asks.
resource "time_sleep" "dns" {
  count           = local.manage_dns ? 1 : 0
  create_duration = "60s"
  # Waits again when the records change to another app.
  triggers   = { target = local.front.ingress[0].fqdn }
  depends_on = [cloudflare_dns_record.hub_cname, cloudflare_dns_record.hub_verification]
}

# Azure checks the DNS records before it adds the name, and then issues and renews a free certificate for
# it. Without a certificate id Azure makes the managed one itself; it sets the two fields below
# afterwards, so Terraform must not try to change them back.
resource "azurerm_container_app_custom_domain" "hub" {
  count            = var.custom_domain != "" ? 1 : 0
  name             = var.custom_domain
  container_app_id = local.front.id

  depends_on = [time_sleep.dns]

  lifecycle {
    ignore_changes = [certificate_binding_type, container_app_environment_certificate_id]
  }
}

# Adding the name does not make its certificate: the hostname stays unbound ("Disabled") and HTTPS fails.
# Azure makes the free managed certificate and attaches it with this command, or, behind Cloudflare, attaches the
# Origin CA certificate (hub_cloudflare.tf). It waits until the certificate is issued, which can take a while. It
# runs again only when the hostname, the app or the certificate changes, never on an ordinary deploy, and it is
# safe to repeat. The deploy has signed in with az already.
resource "terraform_data" "hub_certificate" {
  count = var.custom_domain != "" ? 1 : 0
  # The certificate joins the list only behind Cloudflare, so turning this on or off re-binds, and an ordinary deploy does not.
  triggers_replace = concat([azurerm_container_app_custom_domain.hub[0].id, local.front.id], azurerm_container_app_environment_certificate.hub_origin[*].id)

  provisioner "local-exec" {
    command = join(" ", [
      "az containerapp hostname bind",
      "--resource-group ${data.azurerm_resource_group.this.name}",
      "--name ${local.front.name}",
      "--hostname ${var.custom_domain}",
      "--environment ${local.own_environment ? azurerm_container_app_environment.this[0].id : data.azurerm_container_app_environment.shared[0].id}",
      local.hub_cf ? "--certificate ${azurerm_container_app_environment_certificate.hub_origin[0].id}" : "--validation-method CNAME",
    ])
  }
}

# ---------------------------------------------------------------- image publisher

# The identity the Keeper OS image workflow (ck-os) signs in as to upload an image to the downloads container.
# Only when image_publisher_subject is set. ck-os signs in from its develop environment for develop builds and from
# its production environment for releases, so each environment names its own subject.
resource "azurerm_user_assigned_identity" "image_publisher" {
  count               = var.image_publisher_subject != "" ? 1 : 0
  name                = local.names.publish_identity
  resource_group_name = data.azurerm_resource_group.this.name
  location            = data.azurerm_resource_group.this.location
  tags                = var.tags
}

resource "azurerm_federated_identity_credential" "image_publisher" {
  count                     = var.image_publisher_subject != "" ? 1 : 0
  name                      = "github-image-publish"
  user_assigned_identity_id = azurerm_user_assigned_identity.image_publisher[0].id
  issuer                    = "https://token.actions.githubusercontent.com"
  subject                   = var.image_publisher_subject
  audience                  = ["api://AzureADTokenExchange"]
}

# The container only, not the account: the publisher cannot reach the recordings.
resource "azurerm_role_assignment" "image_publisher" {
  count                = var.image_publisher_subject != "" ? 1 : 0
  scope                = azurerm_storage_container.downloads.id
  role_definition_name = "Storage Blob Data Contributor"
  principal_id         = azurerm_user_assigned_identity.image_publisher[0].principal_id
}
