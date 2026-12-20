# Defender for Cloud settings for one subscription (develop or production): who gets alerts, and the checks of the
# default policy (ASC Default) that are accepted on purpose, each with its reason, so the secure score shows real gaps.

data "azurerm_subscription" "current" {}

locals {
  asc_default = "${data.azurerm_subscription.current.id}/providers/Microsoft.Authorization/policyAssignments/SecurityCenterBuiltIn"

  exemptions = {
    ck-no-private-network = {
      category     = "Waiver"
      display_name = "Accepted: no private network"
      description  = "No VNet: private endpoints cost about USD 45/month per environment and need a Container Apps rebuild. Firewalls would block GitHub Actions deploys and the public downloads/website storage. Guarded by Entra-only auth (no keys), RBAC per identity, TLS 1.2. Revisit if the budget grows."
      references = [
        "azureCosmosDBAccountsShouldHaveFirewallRulesMonitoringEffect",
        "azureCosmosDBShouldDisablePublicNetworkAccess",
        "cosmosDBAaccountsShouldUsePrivateLink",
        "firewallShouldBeEnabledOnKeyVaultMonitoringEffect",
        "privateEndpointShouldBeConfiguredForKeyVaultMonitoringEffect",
        "storageAccountsShouldRestrictNetworkAccessUsingVirtualNetworkRulesMonitoringEffect",
        "storageAccountShouldUseAPrivateLinkConnectionMonitoringEffect",
      ]
    }
    ck-paid-defender-plans = {
      category     = "Waiver"
      display_name = "Accepted: paid Defender plans off"
      description  = "Defender CSPM/Storage/Key Vault/Resource Manager plans cost more than the EUR 15/month budget. Free foundational CSPM and high-severity alert emails stay on."
      references = [
        "defenderForStorageShouldBeEnabledMonitoring",
        "keyVaultsAdvancedDataSecurityMonitoringEffect",
        "MicrosoftDefenderCSPMShouldBeEnabledMonitoringEffect",
        "AzureDefenderForResourceManagerShouldBeEnabledMonitoringEffect",
      ]
    }
    ck-single-owner = {
      category     = "Waiver"
      display_name = "Accepted: one owner"
      description  = "One maintainer runs the project; there is no second person to make Owner."
      references   = ["identityDesignateMoreThanOneOwnerMonitoring"]
    }
    ck-service-bus-logs = {
      category     = "Mitigated"
      display_name = "Service Bus logs: workspace, not legacy retention"
      description  = "Prod sends OperationalLogs to Log Analytics (audit-logs, 30-day workspace retention); the check wants the retired per-setting retention. Dev has audit_logs off to stay under the log cap."
      references   = ["diagnosticsLogsInServiceBusMonitoring"]
    }
  }
}

# shortcut: subscription scope also hides these checks on resources added later; narrow the scope if that matters.
resource "azurerm_subscription_policy_exemption" "accepted" {
  for_each                        = local.exemptions
  name                            = each.key
  subscription_id                 = data.azurerm_subscription.current.id
  policy_assignment_id            = local.asc_default
  exemption_category              = each.value.category
  display_name                    = each.value.display_name
  description                     = each.value.description
  policy_definition_reference_ids = each.value.references
}

resource "azurerm_security_center_contact" "default" {
  name                = "default"
  email               = var.security_email
  alert_notifications = true
  alerts_to_admins    = true
}
